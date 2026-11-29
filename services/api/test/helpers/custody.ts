import type { AppContext } from "../../src/context";
import { custodyPilotSchema } from "../../src/config";
import { consentToDelivery, type DeliveryConsent } from "../../src/services/delivery";
import { setWants } from "../../src/services/listings";
import { generateAllOptions } from "../../src/matching/engine";
import { loadGraph } from "../../src/services/matching";
import { createOfferFromOption, listOffersForTrader } from "../../src/services/offers";
import { newId, iso } from "../../src/context";
import { publish, trader } from "./fixtures";

// Synthetic test fixtures only; production has no default fees, offices or tracking.
export const TEST_OFFICE = { carrier: "test-carrier", officeId: "test-office", officeName: "Test pickup office" };
export async function configurePilot(ctx: AppContext, ids: string[]) {
  const operator = await trader(ctx, "Test custody operator");
  ctx.config.adminTraderIds.push(operator.trader.id);
  ctx.config.operatorTraderId = operator.trader.id;
  ctx.config.operatorApiKey = "test-only-operator-service-key-00000000";
  ctx.config.custodyPilot = custodyPilotSchema.parse({
    staffed: true, traderIds: [...new Set([...(ctx.config.custodyPilot?.traderIds ?? []), ...ids])],
    version: "test-terms-1", custodian: "Synthetic custodian", operatingHours: "Synthetic staffed hours",
    hubName: "Synthetic hub", hubAddress: "Synthetic hub address", contact: "test@example.invalid",
    fees: "Synthetic fixed tariff: 12 EUR including intake, inspection, onward/return delivery. No charge is made by these tests.",
    feeCap: { amount: 12, currency: "EUR" }, returnProcedure: "Test operator returns every physically received parcel before reservations are freed.",
    intakeDeadlineHours: 48, pickupOffices: [TEST_OFFICE],
  });
  return operator;
}
export const testConsent = (ctx: AppContext): DeliveryConsent => ({ termsVersion: ctx.config.custodyPilot!.version, pickupOffice: TEST_OFFICE, contactName: "Test Name", phone: "test-phone" });
export async function consentEveryone(ctx: AppContext, offerId: string) {
  const ps = await ctx.db.selectFrom("offer_participants").select("trader_id").where("offer_id", "=", offerId).execute();
  for (const p of ps) await consentToDelivery(ctx, p.trader_id, offerId, testConsent(ctx));
}
/** Two competing 3-cycles share A and D. The B/C final accept races for the shared items. */
export async function sharedCustody(ctx: AppContext, tag = "") {
  const [a, b, c, d] = await Promise.all(["A", "B", "C", "D"].map((n) => trader(ctx, n + tag)));
  const [A, B, C, D] = [a!, b!, c!, d!].map((t) => t.trader.id) as [string, string, string, string];
  const operator = await configurePilot(ctx, [A, B, C, D]);
  const [a1, b1, c1, d1] = await Promise.all([A, B, C, D].map((id, i) => publish(ctx, id, `test item ${i} ${tag}`, [100, 120]))) as [string, string, string, string];
  for (const [owner, listing, likes] of [[B, b1, [a1]], [C, c1, [a1]], [D, d1, [b1, c1]], [A, a1, [d1]]] as [string, string, string[]][]) await setWants(ctx, owner, listing, { likes, request: "" });
  // Seed a pre-upgrade overlapping snapshot to keep reservation-race regressions meaningful.
  // New creation must never produce this state; a separate test checks that invariant.
  await ctx.db.updateTable("offers").set({ status: "canceled" }).where("id", "in", ctx.db.selectFrom("offer_participants").select("offer_id").where("trader_id", "=", A)).execute();
  const { options } = generateAllOptions(await loadGraph(ctx), { ...ctx.config.match, minCycleLength: 3 });
  const optionB = options.find((o) => o.participantIds.includes(B))!;
  const optionC = options.find((o) => o.participantIds.includes(C))!;
  const withB = (await createOfferFromOption(ctx, optionB))!;
  const withC = newId();
  const template = await ctx.db.selectFrom("offers").selectAll().where("id", "=", withB).executeTakeFirstOrThrow();
  await ctx.db.insertInto("offers").values({ ...template, id: withC, signature: optionC.signature, created_at: new Date(Date.parse(template.created_at) + 1).toISOString() }).execute();
  const receiverOf = new Map(optionC.legs.map((l) => [l.listingId, l.receiverId]));
  await ctx.db.insertInto("offer_participants").values(optionC.legs.map((l, position) => ({
    offer_id: withC, trader_id: l.receiverId, position, give_listing_id: l.receiverListingId, receive_listing_id: l.listingId,
    give_to_id: receiverOf.get(l.receiverListingId)!, receive_from_id: l.giverId, receive_rank: l.receiverRank, value_gap: l.valueGap,
    decision: "pending" as const, decided_at: null, handover_code: null, wrong_attempts: 0, received_at: null,
  }))).execute();
  await consentEveryone(ctx, withB);
  await consentEveryone(ctx, withC);
  return { A, B, C, D, a1, b1, c1, d1, withB, withC, operator, accounts: [a!, b!, c!, d!] };
}
