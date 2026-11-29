import { requireActive } from "./trust-policy";
import { z } from "zod";
import type { AppContext, Tx } from "../context";
import { iso, withTx } from "../context";
import { conflict, unprocessable } from "../errors";
import { loadSummaries } from "./listing-views";
import { cancelOpenOffers } from "./offers";
import { refreshMarketplace } from "./matching";

export type Wants = { likes: string[]; request: string };
const text = (max: number) => z.string().trim().min(1).max(max);
export const courierProfileSchema = z.object({ contactName: text(150), phone: text(40), pickupOffice: z.object({ carrier: text(80), officeId: text(100), officeName: text(200) }).strict() }).strict();
export type CourierProfile = z.infer<typeof courierProfileSchema>;
export async function getAccountWants(ctx: AppContext, traderId: string): Promise<Wants> {
  const row = await ctx.db.selectFrom("trader_preferences").select("wants_json").where("trader_id", "=", traderId).executeTakeFirst();
  return row?.wants_json ? JSON.parse(row.wants_json) as Wants : { likes: [], request: "" };
}
export async function setAccountWants(ctx: AppContext, traderId: string, input: Wants) {
  if (new Set(input.likes).size !== input.likes.length) throw unprocessable("duplicate_likes", "Each item can be liked once.");
  await withTx(ctx, async (tx) => {
    await tx.trx.insertInto("trader_preferences").values({ trader_id: traderId, wants_json: null, courier_json: null, cooldown_until: null }).onConflict((oc) => oc.doNothing()).execute();
    await requireActive(tx.trx, traderId);
    const old = await tx.trx.selectFrom("trader_preferences").select("wants_json").where("trader_id", "=", traderId).executeTakeFirstOrThrow();
    const retained = old.wants_json ? (JSON.parse(old.wants_json) as Wants).likes : [];
    if (input.likes.length) {
      const rows = await tx.trx.selectFrom("listings").select(["id", "owner_id", "status"]).where("id", "in", input.likes).execute();
      if (rows.length !== input.likes.length || rows.some((r) => r.owner_id === traderId || (r.status !== "published" && !retained.includes(r.id)))) throw unprocessable("invalid_like", "Pick published items belonging to other traders.");
    }
    await tx.trx.updateTable("trader_preferences").set({ wants_json: JSON.stringify(input) }).where("trader_id", "=", traderId).execute();
    // Changing account picks supersedes per-listing preferences for future offers; preserve confirmed custody.
    const active = await tx.trx.selectFrom("offer_participants").innerJoin("offers", "offers.id", "offer_participants.offer_id").select(["offer_id", "receive_listing_id"]).where("trader_id", "=", traderId).where("offers.status", "=", "open").execute();
    const invalid = active.filter((p) => !input.likes.includes(p.receive_listing_id)).map((p) => p.offer_id);
    if (invalid.length) await cancelOpenOffers(tx, ctx, invalid, "Account picks changed");
    for (const p of active.filter((p) => input.likes.includes(p.receive_listing_id))) await tx.trx.updateTable("offer_participants").set({ receive_rank: input.likes.indexOf(p.receive_listing_id) }).where("offer_id", "=", p.offer_id).where("trader_id", "=", traderId).execute();
  });
  await refreshMarketplace(ctx);
  return getAccountWants(ctx, traderId);
}
export function canonicalProfile(ctx: AppContext, input: CourierProfile): CourierProfile {
  const office = ctx.config.custodyPilot?.pickupOffices.find((o) => o.carrier === input.pickupOffice.carrier && o.officeId === input.pickupOffice.officeId && o.officeName === input.pickupOffice.officeName);
  if (!office) throw conflict("pickup_office_unavailable", "Select a configured pickup office.");
  return { contactName: input.contactName, phone: input.phone, pickupOffice: office };
}
export async function saveProfile(tx: Tx, traderId: string, input: CourierProfile) {
  const profile: CourierProfile = { contactName: input.contactName, phone: input.phone, pickupOffice: input.pickupOffice };
  await tx.trx.insertInto("trader_preferences").values({ trader_id: traderId, wants_json: null, courier_json: JSON.stringify(profile), cooldown_until: null })
    .onConflict((oc) => oc.column("trader_id").doUpdateSet({ courier_json: JSON.stringify(profile) })).execute();
  await requireActive(tx.trx, traderId);
}
export async function getCourierProfile(ctx: AppContext, traderId: string) {
  const row = await ctx.db.selectFrom("trader_preferences").select("courier_json").where("trader_id", "=", traderId).executeTakeFirst();
  return { profile: row?.courier_json ? JSON.parse(row.courier_json) as CourierProfile : null, pickupOffices: ctx.config.custodyPilot?.pickupOffices ?? [] };
}
export async function setCourierProfile(ctx: AppContext, traderId: string, input: CourierProfile) {
  const profile = canonicalProfile(ctx, input);
  await withTx(ctx, (tx) => saveProfile(tx, traderId, profile));
  return getCourierProfile(ctx, traderId);
}
export async function accountInterests(ctx: AppContext, traderId: string) {
  const listings = await ctx.db.selectFrom("listings").select("id").where("owner_id", "=", traderId).where("status", "in", ["published", "reserved"]).execute();
  const ids = listings.map((l) => l.id);
  if (!ids.length) return { items: [] };
  const interested = new Map(ids.map((id) => [id, new Set<string>()]));
  const picks = await ctx.db.selectFrom("trader_preferences").select(["trader_id", "wants_json"]).where("wants_json", "is not", null).execute();
  const overrides = new Set(picks.map((p) => p.trader_id));
  for (const p of picks) for (const id of (JSON.parse(p.wants_json!) as Wants).likes) if (p.trader_id !== traderId) interested.get(id)?.add(p.trader_id);
  const wants = await ctx.db.selectFrom("listing_wants").innerJoin("listings", "listings.id", "listing_wants.listing_id").select(["listings.owner_id", "listing_wants.liked_listing_id"]).where("listing_wants.liked_listing_id", "in", ids).execute();
  for (const p of wants) if (p.owner_id !== traderId && !overrides.has(p.owner_id)) interested.get(p.liked_listing_id)?.add(p.owner_id);
  const offers = await ctx.db.selectFrom("offer_participants").innerJoin("offers", "offers.id", "offer_participants.offer_id").select(["give_listing_id", "offer_id"]).where("trader_id", "=", traderId).where("offers.status", "=", "open").where("offers.expires_at", ">", iso(ctx)).execute();
  const summaries = await loadSummaries(ctx, ids);
  return { items: ids.filter((id) => interested.get(id)!.size > 0).map((id) => ({ listing: summaries.get(id)!, count: interested.get(id)!.size, offerIds: offers.filter((o) => o.give_listing_id === id).map((o) => o.offer_id) })) };
}
