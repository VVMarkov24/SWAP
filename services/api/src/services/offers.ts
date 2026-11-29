import { unsafeParticipants } from "./trust-policy";
import type { AppContext, Tx } from "../context";
import { conflict, notFound, AppError } from "../errors";
import { iso, newId, withTx } from "../context";
import type { OfferParticipantsTable, OffersTable, OfferStatus } from "../db/types";
import type { Option } from "../matching/types";
import type { HandoverInput } from "../schemas";
import { loadSummaries, ESTIMATE_NOTE } from "./listing-views";
import { getTraders, toPublicTrader } from "./traders";

import { refreshMarketplace } from "./matching";
import type { Wants } from "./preferences";
import { deliveryView, isLegacyHandover, requireDeliveryConsent, startCustody } from "./delivery";

export type OfferRow = OffersTable;
export type ParticipantRow = OfferParticipantsTable;

export const MAX_CODE_ATTEMPTS = 5;
export const REASON_ITEM_CONFIRMED = "Another swap with this item was confirmed";
const LIVE: OfferStatus[] = ["open", "confirmed", "handover"];
const n = (r: { numUpdatedRows: bigint } | undefined): number => Number(r?.numUpdatedRows ?? 0n);

class Rollback extends Error {}

// ---------------------------------------------------------------------------------------------------------
// Creation (called by the matching service)
// ---------------------------------------------------------------------------------------------------------

/**
 * Persists one option as an `open` offer. Idempotent: a live offer for the same cycle (unique partial index)
 * or a previously declined cycle yields null. Re-checks item availability and every like under the write lock. Notifies every participant with `offer_new`.
 */
export async function createOfferFromOption(ctx: AppContext, option: Option): Promise<string | null> {
  const traders = await getTraders(ctx, option.participantIds);
  const id = newId();
  const now = iso(ctx);
  const expires = new Date(ctx.clock().getTime() + ctx.config.offerTtlHours * 3_600_000).toISOString();
  const receiverOfListing = new Map(option.legs.map((l) => [l.listingId, l.receiverId]));

  try {
    return await withTx(ctx, async ({ trx, notify }) => {
      const ins = await trx
        .insertInto("offers")
        .values({
          id,
          signature: option.signature,
          status: "open",
          size: option.size,
          declined_by: null,
          cancel_reason: null,
          max_value_gap: option.maxValueGap,
          unestimated_legs: option.unestimatedLegs,
          includes_test: [...traders.values()].some((t) => t.is_test === 1) ? 1 : 0,
          handover_method: null,
          handover_json: null,
          created_at: now,
          expires_at: expires,
          confirmed_at: null,
          completed_at: null,
          updated_at: now,
        })
        .onConflict((oc) => oc.doNothing())
        .executeTakeFirst();
      if (Number(ins?.numInsertedOrUpdatedRows ?? 0n) === 0) throw new Rollback(); // a live offer for this cycle exists

      const listingIds = option.legs.map((l) => l.listingId);
      const pilot = ctx.config.custodyPilot;
      if (option.size < 3 || option.size > 5 || !pilot || !ctx.config.adminTraderIds.length || (pilot.traderIds.length && option.participantIds.some((id) => !pilot.traderIds.includes(id)))) throw new Rollback();
      if (await unsafeParticipants(trx, option.participantIds)) throw new Rollback();
      const hidden = await trx.selectFrom("listing_moderation").select("listing_id").where("listing_id", "in", listingIds).where("hidden", "=", 1).executeTakeFirst();
      if (hidden) throw new Rollback();
      const overlap = await trx.selectFrom("offer_participants").innerJoin("offers", "offers.id", "offer_participants.offer_id").select("offer_id").where("offers.status", "in", LIVE).where("offers.id", "!=", id).where((eb) => eb.or([eb("give_listing_id", "in", listingIds), eb("trader_id", "in", option.participantIds)])).executeTakeFirst();
      if (overlap) throw new Rollback();
      const prefs = await trx.selectFrom("trader_preferences").selectAll().where("trader_id", "in", option.participantIds).execute();
      if (prefs.some((p) => p.cooldown_until && p.cooldown_until > now)) throw new Rollback();
      const published = await trx
        .selectFrom("listings")
        .select("id")
        .where("id", "in", listingIds)
        .where("status", "=", "published")
        .execute();
      if (published.length !== listingIds.length) throw new Rollback();
      const checking = await trx.selectFrom("valuation_jobs").innerJoin("listings", "listings.id", "valuation_jobs.listing_id").select("valuation_jobs.id").where("listings.id", "in", listingIds).whereRef("valuation_jobs.listing_version", "=", "listings.version").where("valuation_jobs.status", "in", ["queued", "running"]).executeTakeFirst();
      if (checking) throw new Rollback();

      const declined = await trx.selectFrom("offers").select("id")
        .where("signature", "=", option.signature)
        .where("status", "=", "declined")
        .executeTakeFirst();
      if (declined) throw new Rollback();

      const wants = await trx.selectFrom("listing_wants").select(["listing_id", "liked_listing_id", "rank"])
        .where("listing_id", "in", listingIds)
        .where("liked_listing_id", "in", listingIds)
        .execute();
      const ranks = new Map(wants.map((want) => [`${want.listing_id}:${want.liked_listing_id}`, want.rank]));
      const currentRank = (leg: Option["legs"][number]) => {
        const pref = prefs.find((p) => p.trader_id === leg.receiverId)?.wants_json;
        if (!pref) return ranks.get(`${leg.receiverListingId}:${leg.listingId}`);
        const rank = (JSON.parse(pref) as Wants).likes.indexOf(leg.listingId);
        return rank < 0 ? undefined : rank;
      };
      if (option.legs.some((leg) => currentRank(leg) === undefined)) throw new Rollback();

      const busy = await trx
        .selectFrom("offer_participants")
        .innerJoin("offers", "offers.id", "offer_participants.offer_id")
        .select("offer_participants.trader_id")
        .where("offers.status", "in", ["confirmed", "handover"])
        .where("offer_participants.trader_id", "in", option.participantIds)
        .executeTakeFirst();
      if (busy) throw new Rollback();

      await trx
        .insertInto("offer_participants")
        .values(
          option.legs.map((l, position) => ({
            offer_id: id,
            trader_id: l.receiverId,
            position,
            give_listing_id: l.receiverListingId,
            receive_listing_id: l.listingId,
            give_to_id: receiverOfListing.get(l.receiverListingId)!,
            receive_from_id: l.giverId,
            receive_rank: currentRank(l)!,
            value_gap: l.valueGap,
            decision: "pending" as const,
            decided_at: null,
            handover_code: null,
            wrong_attempts: 0,
            received_at: null,
          })),
        )
        .execute();

      for (const l of option.legs) {
        await notify(l.receiverId, "offer_new", { offerId: id, size: option.size });
      }
      return id;
    });
  } catch (e) {
    if (e instanceof Rollback) return null;
    throw e;
  }
}

// ---------------------------------------------------------------------------------------------------------
// Cancellation helpers (inside a transaction)
// ---------------------------------------------------------------------------------------------------------

/**
 * Cancels every OPEN offer that touches any of the given listings or traders (except `exceptOfferId`) and
 * notifies all their participants. Returns the canceled offer ids.
 */
export async function cancelOpenOffersTouching(
  tx: Tx,
  ctx: AppContext,
  touch: { listingIds?: string[]; traderIds?: string[]; exceptOfferId?: string },
  reason: string,
): Promise<string[]> {
  const { trx } = tx;
  const listingIds = touch.listingIds ?? [];
  const traderIds = touch.traderIds ?? [];
  if (listingIds.length === 0 && traderIds.length === 0) return [];
  let q = trx
    .selectFrom("offers")
    .innerJoin("offer_participants", "offer_participants.offer_id", "offers.id")
    .select("offers.id")
    .distinct()
    .where("offers.status", "=", "open")
    .where((eb) =>
      eb.or([
        ...(listingIds.length ? [eb("offer_participants.give_listing_id", "in", listingIds)] : []),
        ...(traderIds.length ? [eb("offer_participants.trader_id", "in", traderIds)] : []),
      ]),
    );
  if (touch.exceptOfferId) q = q.where("offers.id", "!=", touch.exceptOfferId);
  const ids = (await q.execute()).map((r) => r.id).sort();
  return cancelOpenOffers(tx, ctx, ids, reason);
}

export async function cancelOpenOffers(tx: Tx, ctx: AppContext, ids: string[], reason: string): Promise<string[]> {
  if (ids.length === 0) return [];
  const now = iso(ctx);
  await tx.trx
    .updateTable("offers")
    .set({ status: "canceled", cancel_reason: reason, updated_at: now })
    .where("id", "in", ids)
    .where("status", "=", "open")
    .execute();
  await tx.trx.deleteFrom("custody_deliveries").where("offer_id", "in", ids).where("offer_id", "in", tx.trx.selectFrom("offers").select("id").where("status", "=", "canceled")).execute();
  const ps = await tx.trx
    .selectFrom("offer_participants")
    .select(["offer_id", "trader_id"])
    .where("offer_id", "in", ids)
    .orderBy("offer_id")
    .orderBy("position")
    .execute();
  for (const p of ps) await tx.notify(p.trader_id, "offer_canceled", { offerId: p.offer_id, reason });
  return ids;
}

// ---------------------------------------------------------------------------------------------------------
// Decisions
// ---------------------------------------------------------------------------------------------------------

async function requireParticipant(ctx: AppContext, offerId: string, traderId: string): Promise<void> {
  const p = await ctx.db
    .selectFrom("offer_participants")
    .select("trader_id")
    .where("offer_id", "=", offerId)
    .where("trader_id", "=", traderId)
    .executeTakeFirst();
  if (!p) throw notFound("Offer");
}

type Outcome = { ok: true } | { ok: false; error: AppError };

/**
 * Accept an offer. Idempotent per trader. When the last participant accepts, the offer is confirmed in the
 * SAME transaction:
 *   1. the decision flip is a conditional UPDATE and the transaction's first statement (takes the write lock),
 *   2. every item is reserved with a compare-and-set (`published` -> `reserved`); if any fails, nothing is kept,
 *   3. the offer becomes `confirmed` and handover codes are drawn,
 *   4. every other open offer that touches these items or people is canceled.
 * Two offers sharing an item therefore cannot both confirm: the second finds its offer canceled or its item
 * already reserved.
 */
export async function acceptOffer(ctx: AppContext, traderId: string, offerId: string): Promise<void> {
  await requireParticipant(ctx, offerId, traderId);
  const outcome = await withTx<Outcome>(ctx, async (tx) => {
    const { trx } = tx;
    const now = iso(ctx);
    const flipped = n(
      await trx
        .updateTable("offer_participants")
        .set({ decision: "accepted", decided_at: now })
        .where("offer_id", "=", offerId)
        .where("trader_id", "=", traderId)
        .where("decision", "=", "pending")
        .where((eb) =>
          eb.exists(
            eb
              .selectFrom("offers")
              .select("offers.id")
              .where("offers.id", "=", offerId)
              .where("offers.status", "=", "open")
              .where("offers.expires_at", ">", now),
          ),
        )
        .executeTakeFirst(),
    );
    const offer = await trx.selectFrom("offers").selectAll().where("id", "=", offerId).executeTakeFirstOrThrow();

    if (offer.status === "open" && offer.expires_at > now) {
      const participants = await trx.selectFrom("offer_participants").selectAll().where("offer_id", "=", offerId).execute();
      const hidden = await trx.selectFrom("listing_moderation").select("listing_id").where("listing_id", "in", participants.map((p) => p.give_listing_id)).where("hidden", "=", 1).executeTakeFirst();
      if (hidden || await unsafeParticipants(trx, participants.map((p) => p.trader_id))) {
        await cancelOpenOffers(tx, ctx, [offerId], "A participant or listing is unavailable");
        return { ok: false, error: conflict("offer_not_open", "A participant or listing is unavailable.") };
      }
      await requireDeliveryConsent(tx, ctx, offer, participants, traderId);
    }
    if (flipped === 0) {
      if (offer.status === "open" && offer.expires_at <= now) {
        await expireInTx(tx, ctx, offerId);
        return { ok: false, error: conflict("offer_expired", "This offer has expired.") };
      }
      if (offer.status !== "open") {
        return { ok: false, error: conflict("offer_not_open", `This offer is ${offer.status} and can no longer be accepted.`, { status: offer.status }) };
      }
      return { ok: true }; // already accepted by this trader
    }

    const ps = await trx
      .selectFrom("offer_participants")
      .selectAll()
      .where("offer_id", "=", offerId)
      .orderBy("position")
      .execute();
    for (const p of ps) {
      if (p.trader_id !== traderId) await tx.notify(p.trader_id, "offer_accepted_by_other", { offerId, acceptedBy: traderId });
    }
    if (ps.some((p) => p.decision !== "accepted")) return { ok: true };
    return confirmInTx(tx, ctx, offer, ps);
  });
  if (!outcome.ok) throw outcome.error;
  await refreshMarketplace(ctx);
}

async function confirmInTx(tx: Tx, ctx: AppContext, offer: OfferRow, ps: ParticipantRow[]): Promise<Outcome> {
  const { trx } = tx;
  const now = iso(ctx);
  const abort = async (reason: string, code: string): Promise<Outcome> => {
    await cancelOpenOffers(tx, ctx, [offer.id], reason);
    return { ok: false, error: conflict(code, reason) };
  };

  const traderIds = ps.map((p) => p.trader_id);
  const itemIds = ps.map((p) => p.give_listing_id);
  const checking = await trx.selectFrom("valuation_jobs").innerJoin("listings", "listings.id", "valuation_jobs.listing_id").select("valuation_jobs.id").where("listings.id", "in", itemIds).whereRef("valuation_jobs.listing_version", "=", "listings.version").where("valuation_jobs.status", "in", ["queued", "running"]).executeTakeFirst();
  if (checking) return abort("An item's automatic check is still pending", "listing_check_pending");

  const busy = await trx
    .selectFrom("offer_participants")
    .innerJoin("offers", "offers.id", "offer_participants.offer_id")
    .select("offer_participants.trader_id")
    .where("offers.status", "in", ["confirmed", "handover"])
    .where("offer_participants.trader_id", "in", traderIds)
    .where("offers.id", "!=", offer.id)
    .executeTakeFirst();
  if (busy) return abort("A participant is already in a swap that is being handed over", "participant_busy");

  const reserved: string[] = [];
  for (const itemId of itemIds) {
    const r = await trx
      .updateTable("listings")
      .set({ status: "reserved", updated_at: now })
      .where("id", "=", itemId)
      .where("status", "=", "published")
      .executeTakeFirst();
    if (n(r) === 1) reserved.push(itemId);
    else break;
  }
  if (reserved.length !== itemIds.length) {
    // Undo only what this transaction reserved. We hold the write lock, so nobody else touched these rows.
    if (reserved.length) {
      await trx.updateTable("listings").set({ status: "published", updated_at: now }).where("id", "in", reserved).where("status", "=", "reserved").execute();
    }
    return abort("An item in this swap is no longer available", "item_unavailable");
  }

  const upd = await trx
    .updateTable("offers")
    .set({ status: "confirmed", confirmed_at: now, updated_at: now })
    .where("id", "=", offer.id)
    .where("status", "=", "open")
    .executeTakeFirst();
  if (n(upd) !== 1) throw new Error("offer left open state during confirmation"); // cannot happen under the write lock

  await startCustody(tx, ctx, offer.id, ps);

  await cancelOpenOffersTouching(tx, ctx, { listingIds: itemIds, traderIds, exceptOfferId: offer.id }, REASON_ITEM_CONFIRMED);
  for (const p of ps) await tx.notify(p.trader_id, "offer_confirmed", { offerId: offer.id });
  return { ok: true };
}

export async function declineOffer(ctx: AppContext, traderId: string, offerId: string): Promise<void> {
  await requireParticipant(ctx, offerId, traderId);
  const outcome = await withTx<Outcome>(ctx, async (tx) => {
    const now = iso(ctx);
    const r = await tx.trx
      .updateTable("offers")
      .set({ status: "declined", declined_by: traderId, updated_at: now })
      .where("id", "=", offerId)
      .where("status", "=", "open")
      .executeTakeFirst();
    if (n(r) === 0) {
      const o = await tx.trx.selectFrom("offers").select("status").where("id", "=", offerId).executeTakeFirstOrThrow();
      return { ok: false, error: conflict("offer_not_open", `This offer is ${o.status} and can no longer be declined.`, { status: o.status }) };
    }
    await tx.trx.deleteFrom("custody_deliveries").where("offer_id", "=", offerId).execute();
    const ps = await tx.trx.selectFrom("offer_participants").select("trader_id").where("offer_id", "=", offerId).orderBy("position").execute();
    for (const p of ps) if (p.trader_id !== traderId) await tx.notify(p.trader_id, "offer_declined", { offerId, declinedBy: traderId });
    return { ok: true };
  });
  if (!outcome.ok) throw outcome.error;
  await refreshMarketplace(ctx);
}

/** Releases items of a confirmed/handover offer, only while nobody has confirmed receipt yet. */
export async function cancelConfirmedOffer(ctx: AppContext, traderId: string, offerId: string): Promise<void> {
  await requireParticipant(ctx, offerId, traderId);
  const outcome = await withTx<Outcome>(ctx, async (tx) => {
    const { trx } = tx;
    const now = iso(ctx);
    // Acquire the write lock before inspecting custody; labels already represent parcel movement.
    await trx.updateTable("offers").set({ updated_at: now }).where("id", "=", offerId).execute();
    const custody = await trx.selectFrom("custody_deliveries").select("state_json").where("offer_id", "=", offerId).executeTakeFirst();
    if (custody) {
      const state = JSON.parse(custody.state_json) as { phase: string; parcels: Record<string, { status: string }> };
      if (state.phase !== "collecting" || Object.values(state.parcels).some((p) => p.status !== "awaiting_label")) throw conflict("cannot_cancel", "Parcels may have moved; the operator must complete safe returns.");
    }
    const r = await trx
      .updateTable("offers")
      .set({ status: "canceled", cancel_reason: "Canceled by a participant before handover", updated_at: now })
      .where("id", "=", offerId)
      .where("status", "in", ["confirmed", "handover"])

      .where((eb) =>
        eb.not(
          eb.exists(
            eb.selectFrom("offer_participants").select("offer_participants.offer_id").where("offer_participants.offer_id", "=", offerId).where("offer_participants.received_at", "is not", null),
          ),
        ),
      )
      .executeTakeFirst();
    if (n(r) === 0) {
      const o = await trx.selectFrom("offers").select("status").where("id", "=", offerId).executeTakeFirstOrThrow();
      return { ok: false, error: conflict("cannot_cancel", `This offer is ${o.status} or already partly handed over, so it cannot be canceled here.`, { status: o.status }) };
    }
    await trx.deleteFrom("custody_deliveries").where("offer_id", "=", offerId).execute();
    const cooldown = new Date(ctx.clock().getTime() + 24 * 3_600_000).toISOString();
    await trx.insertInto("trader_preferences").values({ trader_id: traderId, wants_json: null, courier_json: null, cooldown_until: cooldown }).onConflict((oc) => oc.column("trader_id").doUpdateSet({ cooldown_until: cooldown })).execute();
    const ps = await trx.selectFrom("offer_participants").select(["trader_id", "give_listing_id"]).where("offer_id", "=", offerId).orderBy("position").execute();
    await trx
      .updateTable("listings")
      .set({ status: "published", updated_at: now })
      .where("id", "in", ps.map((p) => p.give_listing_id))
      .where("status", "=", "reserved")
      .execute();
    for (const p of ps) await tx.notify(p.trader_id, "offer_canceled", { offerId, reason: "Canceled by a participant before handover" });
    return { ok: true };
  });
  if (!outcome.ok) throw outcome.error;
  await refreshMarketplace(ctx);
}

async function expireInTx(tx: Tx, ctx: AppContext, offerId: string): Promise<boolean> {
  const now = iso(ctx);
  const r = await tx.trx
    .updateTable("offers")
    .set({ status: "expired", updated_at: now })
    .where("id", "=", offerId)
    .where("status", "=", "open")
    .where("expires_at", "<=", now)
    .executeTakeFirst();
  if (n(r) === 0) return false;
  await tx.trx.deleteFrom("custody_deliveries").where("offer_id", "=", offerId).execute();
  const ps = await tx.trx.selectFrom("offer_participants").select("trader_id").where("offer_id", "=", offerId).orderBy("position").execute();
  for (const p of ps) await tx.notify(p.trader_id, "offer_expired", { offerId });
  return true;
}

/** Periodic sweep: open offers past their expiry become `expired`. Returns how many. */
export async function expireDueOffers(ctx: AppContext): Promise<number> {
  const due = await ctx.db.selectFrom("offers").select("id").where("status", "=", "open").where("expires_at", "<=", iso(ctx)).orderBy("id").execute();
  let count = 0;
  for (const o of due) if (await withTx(ctx, (tx) => expireInTx(tx, ctx, o.id))) count++;
  return count;
}

// ---------------------------------------------------------------------------------------------------------
// Handover
// ---------------------------------------------------------------------------------------------------------

export async function setHandover(ctx: AppContext, traderId: string, offerId: string, input: HandoverInput): Promise<void> {
  await requireParticipant(ctx, offerId, traderId);
  const before = await ctx.db.selectFrom("offers").selectAll().where("id", "=", offerId).executeTakeFirstOrThrow();
  if (!isLegacyHandover(before)) throw conflict("delivery_managed", "New swaps use the staffed custody pilot. Meetup and placeholder delivery cannot be arranged.");
  const details =
    input.method === "meetup"
      ? { place: input.place, at: input.at }
      : { carrier: input.carrier ?? null, note: input.note ?? null, placeholder: true };

  const outcome = await withTx<Outcome>(ctx, async (tx) => {
    const { trx } = tx;
    const now = iso(ctx);
    const r = await trx
      .updateTable("offers")
      .set({ handover_method: input.method, handover_json: JSON.stringify(details), status: "handover", updated_at: now })
      .where("id", "=", offerId)
      .where("status", "in", ["confirmed", "handover"])
      .where((eb) =>
        eb.not(
          eb.exists(
            eb.selectFrom("offer_participants").select("offer_participants.offer_id").where("offer_participants.offer_id", "=", offerId).where("offer_participants.received_at", "is not", null),
          ),
        ),
      )
      .executeTakeFirst();
    if (n(r) === 0) {
      const o = await trx.selectFrom("offers").select("status").where("id", "=", offerId).executeTakeFirstOrThrow();
      return { ok: false, error: conflict("handover_not_allowed", `Handover cannot be set while the offer is ${o.status}, or after someone has received their item.`, { status: o.status }) };
    }
    const ps = await trx.selectFrom("offer_participants").select("trader_id").where("offer_id", "=", offerId).orderBy("position").execute();
    for (const p of ps) {
      // The code itself is never put in the outbox: the giver reads it from GET /offers/:id.
      await tx.notify(p.trader_id, before.status === "confirmed" ? "handover_code_ready" : "handover_updated", { offerId, method: input.method });
    }
    return { ok: true };
  });
  if (!outcome.ok) throw outcome.error;
}

type ReceiveOutcome =
  | { kind: "received" }
  | { kind: "wrong"; attemptsLeft: number }
  | { kind: "locked" }
  | { kind: "not_handover"; status: OfferStatus };

/**
 * The receiver types the 4-digit code their giver reads out. 5 wrong attempts lock this receiver's entry
 * (423). Attempts are counted with an atomic UPDATE so concurrent guesses cannot exceed the limit.
 * When every receiver has confirmed, the offer completes and items become `swapped`.
 */
export async function confirmReceived(ctx: AppContext, traderId: string, offerId: string, code: string): Promise<void> {
  await requireParticipant(ctx, offerId, traderId);
  const existing = await ctx.db.selectFrom("offers").selectAll().where("id", "=", offerId).executeTakeFirstOrThrow();
  if (!isLegacyHandover(existing)) throw conflict("delivery_managed", "Only the custody operator can attest physical delivery for this swap.");
  const outcome = await withTx<ReceiveOutcome>(ctx, async (tx) => {
    const { trx } = tx;
    const now = iso(ctx);

    const ok = n(
      await trx
        .updateTable("offer_participants")
        .set({ received_at: now })
        .where("offer_id", "=", offerId)
        .where("trader_id", "=", traderId)
        .where("received_at", "is", null)
        .where("wrong_attempts", "<", MAX_CODE_ATTEMPTS)
        .where("handover_code", "=", code)
        .where((eb) => eb.exists(eb.selectFrom("offers").select("offers.id").where("offers.id", "=", offerId).where("offers.status", "=", "handover")))
        .executeTakeFirst(),
    );
    if (ok === 1) {
      const ps = await trx.selectFrom("offer_participants").selectAll().where("offer_id", "=", offerId).orderBy("position").execute();
      if (ps.every((p) => p.received_at !== null)) {
        await trx.updateTable("offers").set({ status: "completed", completed_at: now, updated_at: now }).where("id", "=", offerId).where("status", "=", "handover").execute();
        await trx
          .updateTable("listings")
          .set({ status: "swapped", updated_at: now })
          .where("id", "in", ps.map((p) => p.give_listing_id))
          .where("status", "=", "reserved")
          .execute();
        for (const p of ps) await tx.notify(p.trader_id, "offer_completed", { offerId });
      } else {
        for (const p of ps) if (p.trader_id !== traderId) await tx.notify(p.trader_id, "handover_received", { offerId, receivedBy: traderId });
      }
      return { kind: "received" };
    }

    const wrong = n(
      await trx
        .updateTable("offer_participants")
        .set((eb) => ({ wrong_attempts: eb("wrong_attempts", "+", 1) }))
        .where("offer_id", "=", offerId)
        .where("trader_id", "=", traderId)
        .where("received_at", "is", null)
        .where("wrong_attempts", "<", MAX_CODE_ATTEMPTS)
        .where("handover_code", "!=", code)
        .where((eb) => eb.exists(eb.selectFrom("offers").select("offers.id").where("offers.id", "=", offerId).where("offers.status", "=", "handover")))
        .executeTakeFirst(),
    );
    const me = await trx.selectFrom("offer_participants").selectAll().where("offer_id", "=", offerId).where("trader_id", "=", traderId).executeTakeFirstOrThrow();
    if (wrong === 1) return { kind: "wrong", attemptsLeft: Math.max(0, MAX_CODE_ATTEMPTS - me.wrong_attempts) };
    const offer = await trx.selectFrom("offers").select("status").where("id", "=", offerId).executeTakeFirstOrThrow();
    if (offer.status !== "handover") return { kind: "not_handover", status: offer.status };
    if (me.received_at !== null) return { kind: "received" }; // idempotent repeat
    return { kind: "locked" };
  });

  switch (outcome.kind) {
    case "received":
      return;
    case "wrong":
      throw new AppError(422, "wrong_code", "That code is not right.", { attemptsLeft: outcome.attemptsLeft });
    case "locked":
      throw new AppError(423, "code_locked", `Too many wrong codes (${MAX_CODE_ATTEMPTS}). Ask the giver to check the code, or cancel the swap.`);
    case "not_handover":
      throw conflict("not_in_handover", `Receipt can only be confirmed while the offer is in handover (it is ${outcome.status}).`, { status: outcome.status });
  }
}

// ---------------------------------------------------------------------------------------------------------
// Views
// ---------------------------------------------------------------------------------------------------------

const groupOf = (s: OfferStatus) => (s === "open" ? 0 : s === "confirmed" || s === "handover" ? 1 : 2);

export async function getOfferForTrader(ctx: AppContext, traderId: string, offerId: string) {
  await requireParticipant(ctx, offerId, traderId);
  const offer = await ctx.db.selectFrom("offers").selectAll().where("id", "=", offerId).executeTakeFirst();
  if (!offer) throw notFound("Offer");
  return (await offerViews(ctx, [offer], traderId))[0]!;
}

export async function listOffersForTrader(ctx: AppContext, traderId: string, status?: OfferStatus) {
  let q = ctx.db
    .selectFrom("offers")
    .selectAll("offers")
    .where("offers.id", "in", ctx.db.selectFrom("offer_participants").select("offer_id").where("trader_id", "=", traderId));
  if (status) q = q.where("offers.status", "=", status);
  const offers = await q.execute();
  const views = await offerViews(ctx, offers, traderId);
  const meta = new Map(offers.map((o) => [o.id, o]));
  const gapKey = (g: number | null) => (g === null ? 0 : Math.round(g * 1e6));
  return views.sort((a, b) => {
    const oa = meta.get(a.id)!;
    const ob = meta.get(b.id)!;
    const ga = groupOf(oa.status);
    const gb = groupOf(ob.status);
    if (ga !== gb) return ga - gb;
    if (ga === 0) {
      if (oa.size !== ob.size) return oa.size - ob.size;
      const ua = oa.unestimated_legs > 0 ? 1 : 0;
      const ub = ob.unestimated_legs > 0 ? 1 : 0;
      if (ua !== ub) return ua - ub;
      if (gapKey(oa.max_value_gap) !== gapKey(ob.max_value_gap)) return gapKey(oa.max_value_gap) - gapKey(ob.max_value_gap);
      if (a.you.receiveRank !== b.you.receiveRank) return a.you.receiveRank - b.you.receiveRank;
      return oa.signature < ob.signature ? -1 : oa.signature > ob.signature ? 1 : 0;
    }
    return oa.updated_at < ob.updated_at ? 1 : oa.updated_at > ob.updated_at ? -1 : a.id < b.id ? -1 : 1;
  });
}

export async function offerViews(ctx: AppContext, offers: OfferRow[], viewerId: string) {
  if (offers.length === 0) return [];
  const ids = offers.map((o) => o.id);
  const ps = await ctx.db.selectFrom("offer_participants").selectAll().where("offer_id", "in", ids).orderBy("offer_id").orderBy("position").execute();
  const [traders, summaries] = await Promise.all([
    getTraders(ctx, ps.map((p) => p.trader_id)),
    loadSummaries(ctx, ps.flatMap((p) => [p.give_listing_id, p.receive_listing_id])),
  ]);
  const byOffer = new Map<string, ParticipantRow[]>();
  for (const p of ps) (byOffer.get(p.offer_id) ?? byOffer.set(p.offer_id, []).get(p.offer_id)!).push(p);

  return Promise.all(offers.map(async (o) => {
    const rows = byOffer.get(o.id) ?? [];
    const me = rows.find((p) => p.trader_id === viewerId)!;
    const person = (id: string) => toPublicTrader(traders.get(id)!);
    const toMe = rows.find((p) => p.trader_id === me.give_to_id)!; // the receiver of my item holds the code I read out
    const showCode = o.status === "handover" && isLegacyHandover(o); // codes are meaningless once completed or canceled
    return {
      delivery: await deliveryView(ctx, o, rows, viewerId),
      id: o.id,
      status: o.status,
      size: o.size,
      createdAt: o.created_at,
      expiresAt: o.expires_at,
      confirmedAt: o.confirmed_at ?? undefined,
      completedAt: o.completed_at ?? undefined,
      cancelReason: o.cancel_reason ?? undefined,
      declinedBy: o.declined_by ?? undefined,
      includesTestParticipants: o.includes_test === 1,
      valueFairness: {
        maxValueGap: o.max_value_gap,
        unestimatedLegs: o.unestimated_legs,
        isEstimate: true as const,
        note: ESTIMATE_NOTE,
      },
      acceptedCount: rows.filter((p) => p.decision === "accepted").length,
      you: {
        decision: me.decision,
        receiveRank: me.receive_rank,
        gives: summaries.get(me.give_listing_id)!,
        receives: summaries.get(me.receive_listing_id)!,
        givesTo: person(me.give_to_id),
        receivesFrom: person(me.receive_from_id),
        received: me.received_at !== null,
      },
      participants: rows.map((p) => ({
        trader: person(p.trader_id),
        decision: p.decision,
        gives: summaries.get(p.give_listing_id)!,
        receives: summaries.get(p.receive_listing_id)!,
        received: p.received_at !== null,
      })),
      handover:
        o.status === "confirmed" || o.status === "handover" || o.status === "completed"
          ? {
              method: o.handover_method ?? undefined,
              details: o.handover_json ? (JSON.parse(o.handover_json) as unknown) : undefined,
              /** Read this out to the person you give your item to. Never shown to the receiver of that code. */
              codeToShare: showCode ? (toMe.handover_code ?? undefined) : undefined,
              codeAttemptsLeft: Math.max(0, MAX_CODE_ATTEMPTS - me.wrong_attempts),
              codeLocked: me.wrong_attempts >= MAX_CODE_ATTEMPTS && me.received_at === null,
            }
          : undefined,
    };
  }));
}

export { LIVE as LIVE_OFFER_STATUSES };
