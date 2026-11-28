import type { AppContext } from "../../src/context";
import { custodyPilotSchema } from "../../src/config";
import { consentToDelivery, type DeliveryConsent } from "../../src/services/delivery";
import { setWants } from "../../src/services/listings";
import { listOffersForTrader } from "../../src/services/offers";
import { publish, trader } from "./fixtures";

// Synthetic test fixtures only; production has no default fees, offices or tracking.
export const TEST_OFFICE = { carrier: "test-carrier", officeId: "test-office", officeName: "Test pickup office" };
export async function configurePilot(ctx: AppContext, ids: string[]) {
  const operator = await trader(ctx, "Test custody operator");
  ctx.config.adminTraderIds.push(operator.trader.id);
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
  const offers = await listOffersForTrader(ctx, A, "open");
  const withB = offers.find((o) => o.participants.some((p) => p.trader.id === B))!.id;
  const withC = offers.find((o) => o.participants.some((p) => p.trader.id === C))!.id;
  await consentEveryone(ctx, withB);
  await consentEveryone(ctx, withC);
  return { A, B, C, D, a1, b1, c1, d1, withB, withC, operator, accounts: [a!, b!, c!, d!] };
}
