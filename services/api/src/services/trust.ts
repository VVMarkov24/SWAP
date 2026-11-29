import { unlink } from "node:fs/promises";
import { resolve } from "node:path";
import { randomBytes } from "node:crypto";
import { z } from "zod";
import type { AppContext, Tx } from "../context";
import { iso, newId, sha256, withTx } from "../context";
import { conflict, notFound, unauthorized, unprocessable } from "../errors";
import { cancelOpenOffers, cancelOpenOffersTouching } from "./offers";
import { hiddenFrom, requireActive } from "./trust-policy";

export const reportSchema = z.object({ reason: z.string().trim().min(1).max(2000) }).strict();

export async function reportSafety(ctx: AppContext, reporter: string, type: "trader" | "listing", target: string, reason: string) {
  return withTx(ctx, async ({ trx }) => {
    // Write first: visibility checks and report creation use one serializable snapshot.
    await trx.updateTable("traders").set({ id: reporter }).where("id", "=", reporter).execute();
    await requireActive(trx, reporter);
    const listing = type === "listing" ? await trx.selectFrom("listings").select(["owner_id", "status"]).where("id", "=", target).executeTakeFirst() : undefined;
    const owner = type === "trader" ? target : listing?.owner_id;
    const exists = owner && await trx.selectFrom("traders").select("id").where("id", "=", owner).executeTakeFirst();
    // Existing proposal/history membership lets a trader report after blocking or moderation.
    const shared = owner && await trx.selectFrom("offer_participants as a").innerJoin("offer_participants as b", "a.offer_id", "b.offer_id")
      .select("a.offer_id").where("a.trader_id", "=", reporter).where("b.trader_id", "=", owner)
      .$if(type === "listing", (q) => q.where("b.give_listing_id", "=", target)).executeTakeFirst();
    const published = type === "trader"
      ? owner && await trx.selectFrom("listings").select("id").where("owner_id", "=", owner).where("status", "=", "published").executeTakeFirst()
      : listing?.status === "published";
    if (!exists || !owner || owner === reporter || (!shared && (!published || await hiddenFrom(trx, reporter, owner, type === "listing" ? target : undefined)))) throw notFound("Report target");
    const id = newId();
    await trx.insertInto("safety_reports").values({ id, reporter_id: reporter, target_type: type, target_id: target, reason, created_at: iso(ctx) })
      .onConflict((oc) => oc.columns(["reporter_id", "target_type", "target_id"]).doNothing()).execute();
    const row = await trx.selectFrom("safety_reports").select("id").where("reporter_id", "=", reporter).where("target_type", "=", type).where("target_id", "=", target).executeTakeFirstOrThrow();
    return { id: row.id, status: "received" as const };
  });
}

export async function blockTrader(ctx: AppContext, traderId: string, target: string) {
  if (traderId === target) throw unprocessable("cannot_block_self", "You cannot block yourself.");
  await withTx(ctx, async (tx) => {
    await tx.trx.updateTable("traders").set({ id: traderId }).where("id", "=", traderId).execute();
    await requireActive(tx.trx, traderId);
    const exists = await tx.trx.selectFrom("traders").select("id").where("id", "=", target).executeTakeFirst();
    if (!exists) throw notFound("Trader");
    await tx.trx.insertInto("trader_blocks").values({ blocker_id: traderId, blocked_id: target, created_at: iso(ctx) }).onConflict((oc) => oc.doNothing()).execute();
    const shared = await tx.trx.selectFrom("offer_participants as a").innerJoin("offer_participants as b", "a.offer_id", "b.offer_id")
      .select("a.offer_id").where("a.trader_id", "=", traderId).where("b.trader_id", "=", target).execute();
    await cancelOpenOffers(tx, ctx, shared.map((p) => p.offer_id), "A participant blocked another participant");
  });
}

export async function moderate(ctx: AppContext, type: "trader" | "listing", target: string, enabled: boolean) {
  await withTx(ctx, async (tx) => {
    if (type === "trader") {
      await tx.trx.updateTable("traders").set({ id: target }).where("id", "=", target).execute();
      if (!await tx.trx.selectFrom("traders").select("id").where("id", "=", target).executeTakeFirst()) throw notFound("Trader");
      const old = await tx.trx.selectFrom("trader_safety").select("status").where("trader_id", "=", target).executeTakeFirst();
      if (old && ["deleted", "deletion_pending"].includes(old.status)) throw conflict("account_deletion_requested", "A deletion request cannot be reversed by moderation.");
      await tx.trx.insertInto("trader_safety").values({ trader_id: target, status: enabled ? "suspended" : "active", updated_at: iso(ctx) })
        .onConflict((oc) => oc.column("trader_id").doUpdateSet({ status: enabled ? "suspended" : "active", updated_at: iso(ctx) })).execute();
      if (enabled) await cancelOpenOffersTouching(tx, ctx, { traderIds: [target] }, "A participant is unavailable");
    } else {
      await tx.trx.updateTable("listings").set({ updated_at: iso(ctx) }).where("id", "=", target).execute();
      if (!await tx.trx.selectFrom("listings").select("id").where("id", "=", target).executeTakeFirst()) throw notFound("Listing");
      await tx.trx.insertInto("listing_moderation").values({ listing_id: target, hidden: enabled ? 1 : 0, updated_at: iso(ctx) })
        .onConflict((oc) => oc.column("listing_id").doUpdateSet({ hidden: enabled ? 1 : 0, updated_at: iso(ctx) })).execute();
      if (enabled) await cancelOpenOffersTouching(tx, ctx, { listingIds: [target] }, "A listing is unavailable");
    }
  });
}

/** Only proven unshipped parcels can release reservations. Unknown historical handovers stay locked. */
async function cancelUnshipped(tx: Tx, ctx: AppContext, traderId: string): Promise<string[]> {
  const offers = await tx.trx.selectFrom("offers").selectAll().where("status", "in", ["confirmed", "handover"])
    .where("id", "in", tx.trx.selectFrom("offer_participants").select("offer_id").where("trader_id", "=", traderId)).execute();
  const unresolved: string[] = [];
  for (const offer of offers) {
    const ps = await tx.trx.selectFrom("offer_participants").selectAll().where("offer_id", "=", offer.id).execute();
    const custody = await tx.trx.selectFrom("custody_deliveries").select("state_json").where("offer_id", "=", offer.id).executeTakeFirst();
    const state = custody && JSON.parse(custody.state_json) as { phase: string; parcels: Record<string, { status: string }> } | undefined;
    const safe = !ps.some((p) => p.received_at) && (state
      ? state.phase === "collecting" && ps.every((p) => state.parcels[p.trader_id]?.status === "awaiting_label")
      : offer.status === "confirmed" && !offer.handover_method);
    if (!safe) { unresolved.push(offer.id); continue; }
    await tx.trx.updateTable("offers").set({ status: "canceled", cancel_reason: "Account deletion requested before shipment", updated_at: iso(ctx) }).where("id", "=", offer.id).execute();
    await tx.trx.deleteFrom("custody_deliveries").where("offer_id", "=", offer.id).execute();
    await tx.trx.updateTable("listings").set({ status: "published", updated_at: iso(ctx) }).where("id", "in", ps.map((p) => p.give_listing_id)).where("status", "=", "reserved").execute();
    for (const p of ps) await tx.notify(p.trader_id, "offer_canceled", { offerId: offer.id, reason: "Account deletion requested before shipment" });
  }
  // A configured operator can also have authored evidence for an unresolved parcel.
  const authored = await tx.trx.selectFrom("custody_events").innerJoin("offers", "offers.id", "custody_events.offer_id").select("offer_id").where("actor_id", "=", traderId).where("offers.status", "in", ["open", "confirmed", "handover"]).execute();
  return [...new Set([...unresolved, ...authored.map((e) => e.offer_id)])];
}

async function scrubTerminalHistory(tx: Tx, offerIds: string[], traderId: string) {
  const { trx } = tx;
  if (offerIds.length) {
    // Terminal histories need neither courier contacts nor free-text events/legacy meeting addresses.
    await trx.updateTable("offers").set({ handover_json: null, cancel_reason: null }).where("id", "in", offerIds).execute();
    await trx.deleteFrom("custody_events").where("offer_id", "in", offerIds).execute();
    await trx.deleteFrom("custody_deliveries").where("offer_id", "in", offerIds).execute();
    await trx.updateTable("offer_participants").set({ handover_code: null }).where("offer_id", "in", offerIds).execute();
    await trx.deleteFrom("notifications").where("payload", "like", `%${traderId}%`).execute();
    // Payloads are free text and may contain old display names, addresses or courier notes.
    for (const id of offerIds) await trx.deleteFrom("notifications").where("payload", "like", `%${id}%`).execute();
  }
}

async function scrubOwnedListings(tx: Tx, ctx: AppContext, traderId: string, retained: string[] = []) {
  const { trx } = tx;
  const owned = trx.selectFrom("listings").select("id").where("owner_id", "=", traderId).$if(retained.length > 0, (q) => q.where("id", "not in", retained));
  await trx.deleteFrom("estimate_review_jobs").where("listing_id", "in", owned).execute();
  await trx.deleteFrom("valuation_reports").where((eb) => eb.or([eb("reporter_id", "=", traderId), eb("listing_id", "in", owned)])).execute();
  await trx.deleteFrom("valuation_jobs").where("listing_id", "in", owned).execute();
  await trx.deleteFrom("valuations").where("listing_id", "in", owned).execute();
  await trx.deleteFrom("listing_wants").where((eb) => eb.or([eb("listing_id", "in", owned), eb("liked_listing_id", "in", owned)])).execute();
  const media = await trx.selectFrom("media").select("path").where("listing_id", "in", owned).execute();
  for (const m of media) await trx.insertInto("deleted_media").values(m).onConflict((oc) => oc.doNothing()).execute();
  await trx.deleteFrom("media").where("listing_id", "in", owned).execute();
  await trx.updateTable("listings").set((eb) => ({ title: "Deleted item", description: "", published_description: null, brand: null, model: null, purchase_price_amount: null, purchase_price_currency: null, purchase_date: null, usage_months: null, declared_defects: "[]", locale: null, market_country: null, want_text: "", current_valuation_id: null, status: "withdrawn", version: eb("version", "+", 1), updated_at: iso(ctx) })).where("id", "in", owned).execute();
}

async function eraseAccount(tx: Tx, ctx: AppContext, traderId: string) {
  const { trx } = tx;
  const owned = trx.selectFrom("listings").select("id").where("owner_id", "=", traderId);
  const history = await trx.selectFrom("offer_participants").select("offer_id").where("trader_id", "=", traderId).execute();
  const offerIds = history.map((p) => p.offer_id);
  await scrubTerminalHistory(tx, offerIds, traderId);
  await trx.deleteFrom("custody_events").where("actor_id", "=", traderId).execute();
  await trx.deleteFrom("notifications").where("trader_id", "=", traderId).execute();
  await trx.deleteFrom("trader_preferences").where("trader_id", "=", traderId).execute();
  await trx.deleteFrom("accounts").where("trader_id", "=", traderId).execute();
  await trx.updateTable("ai_spend").set({ owner_id: `erased:${randomBytes(32).toString("hex")}` }).where("owner_id", "=", traderId).execute();
  await trx.deleteFrom("trader_blocks").where((eb) => eb.or([eb("blocker_id", "=", traderId), eb("blocked_id", "=", traderId)])).execute();
  await trx.deleteFrom("safety_reports").where((eb) => eb.or([eb("reporter_id", "=", traderId), eb.and([eb("target_type", "=", "trader"), eb("target_id", "=", traderId)]), eb.and([eb("target_type", "=", "listing"), eb("target_id", "in", owned)])])).execute();
  await scrubOwnedListings(tx, ctx, traderId);
  // Keep only referential tombstones needed by other participants' trade histories.
  await trx.updateTable("traders").set({ display_name: "Deleted account", token_hash: sha256(randomBytes(32).toString("hex")) }).where("id", "=", traderId).execute();
  await trx.updateTable("trader_safety").set({ status: "deleted", updated_at: iso(ctx) }).where("trader_id", "=", traderId).execute();
  await trx.updateTable("account_deletion_requests").set({ status: "completed", completed_at: iso(ctx) }).where("trader_id", "=", traderId).execute();
}

export async function requestAccountDeletion(ctx: AppContext, traderId: string) {
  const receipt = randomBytes(32).toString("hex");
  const unresolved = await withTx(ctx, async (tx) => {
    await tx.trx.updateTable("traders").set({ id: traderId }).where("id", "=", traderId).execute();
    const existing = await tx.trx.selectFrom("trader_safety").select("status").where("trader_id", "=", traderId).executeTakeFirst();
    if (existing?.status === "deleted") throw unauthorized();
    await tx.trx.insertInto("trader_safety").values({ trader_id: traderId, status: "deletion_pending", updated_at: iso(ctx) })
      .onConflict((oc) => oc.column("trader_id").doUpdateSet({ status: "deletion_pending", updated_at: iso(ctx) })).execute();
    await tx.trx.insertInto("account_deletion_requests").values({ trader_id: traderId, receipt_hash: sha256(receipt), status: "pending", requested_at: iso(ctx), completed_at: null })
      .onConflict((oc) => oc.column("trader_id").doUpdateSet({ receipt_hash: sha256(receipt) })).execute();
    await cancelOpenOffersTouching(tx, ctx, { traderIds: [traderId] }, "Account deletion requested");
    const unresolved = await cancelUnshipped(tx, ctx, traderId);
    if (!unresolved.length) await eraseAccount(tx, ctx, traderId);
    else {
      // Retain inspection records only for this account's still-active parcels.
      const active = await tx.trx.selectFrom("offer_participants").innerJoin("offers", "offers.id", "offer_participants.offer_id").select("give_listing_id").where("trader_id", "=", traderId).where("offers.status", "in", ["confirmed", "handover"]).execute();
      await scrubOwnedListings(tx, ctx, traderId, active.map((p) => p.give_listing_id));
      const terminal = await tx.trx.selectFrom("offer_participants").innerJoin("offers", "offers.id", "offer_participants.offer_id").select("offer_id").where("trader_id", "=", traderId).where("offers.status", "not in", ["open", "confirmed", "handover"]).execute();
      await scrubTerminalHistory(tx, terminal.map((p) => p.offer_id), traderId);
      await tx.trx.updateTable("traders").set({ display_name: "Account pending deletion" }).where("id", "=", traderId).execute();
      await tx.trx.deleteFrom("notifications").where("trader_id", "=", traderId).execute();
      await tx.trx.deleteFrom("safety_reports").where("reporter_id", "=", traderId).execute();
      await tx.trx.deleteFrom("valuation_reports").where("reporter_id", "=", traderId).execute();
      // Courier contacts needed for actual delivery remain only in the frozen custody state.
      await tx.trx.deleteFrom("accounts").where("trader_id", "=", traderId).execute();
      await tx.trx.deleteFrom("trader_preferences").where("trader_id", "=", traderId).execute();
    }
    return unresolved;
  });
  await purgeDeletedMedia(ctx);
  return unresolved.length ? { status: "pending" as const, statusUrl: `/account-deletions/${receipt}`, message: "The hub must finish delivery or returns. Only contacts and item evidence needed to resolve active parcels are retained; other profile data is removed now. We will delete the remaining data automatically after resolution; check status here for completion.", support: `/offers/${unresolved[0]}/delivery/problem`, offerIds: unresolved } : undefined;
}

export async function finalizePendingDeletions(ctx: AppContext) {
  const pending = await ctx.db.selectFrom("trader_safety").select("trader_id").where("status", "=", "deletion_pending").execute();
  for (const row of pending) await withTx(ctx, async (tx) => {
    await tx.trx.updateTable("trader_safety").set({ updated_at: iso(ctx) }).where("trader_id", "=", row.trader_id).execute();
    const state = await tx.trx.selectFrom("trader_safety").select("status").where("trader_id", "=", row.trader_id).executeTakeFirst();
    if (state?.status !== "deletion_pending") return;
    if (!(await cancelUnshipped(tx, ctx, row.trader_id)).length) await eraseAccount(tx, ctx, row.trader_id);
  });
  await purgeDeletedMedia(ctx);
}
export async function purgeDeletedMedia(ctx: AppContext) {
  for (const row of await ctx.db.selectFrom("deleted_media").select("path").execute()) {
    try { await unlink(resolve(ctx.config.uploadDir, row.path)).catch((err: NodeJS.ErrnoException) => { if (err.code !== "ENOENT") throw err; }); await ctx.db.deleteFrom("deleted_media").where("path", "=", row.path).execute(); }
    catch { /* Durable retry on the next scheduler sweep; the media route is already revoked. */ }
  }
}
