import { randomUUID } from "node:crypto";
import { afterEach, describe, expect, it } from "vitest";
import { custodyPilotSchema, loadConfig } from "../src/config";
import type { AppContext } from "../src/context";
import { buildApp } from "../src/http/app";
import { acceptOffer, cancelConfirmedOffer, confirmReceived, declineOffer, expireDueOffers, getOfferForTrader, listOffersForTrader, setHandover } from "../src/services/offers";
import { acknowledgeDelivery, consentToDelivery, deliveryEvent, expireCustodyDeadlines, operatorDelivery, reportDeliveryProblem, type DeliveryEvent } from "../src/services/delivery";
import { setWants, withdrawListing } from "../src/services/listings";
import { makeCtx, publish, trader } from "./helpers/fixtures";
import { configurePilot, sharedCustody, testConsent } from "./helpers/custody";

const contexts: AppContext[] = [];
afterEach(async () => { for (const ctx of contexts.splice(0)) await ctx.db.destroy(); });
async function setup() {
  const ctx = await makeCtx(); contexts.push(ctx);
  const s = await sharedCustody(ctx);
  const offerId = s.withB;
  const admin = s.operator.trader.id;
  const ps = [s.A, s.D, s.B];
  const view = () => operatorDelivery(ctx, admin, offerId);
  const event = async (body: Record<string, unknown>) => {
    const input = { note: "Synthetic test evidence", ...(body.type === "fees_approved" ? { payments: ps.map((traderId) => ({ traderId, basis: "waived", reference: "Synthetic operator waiver evidence", amount: 0, currency: "EUR" })) } : {}), ...body, eventId: randomUUID(), expectedVersion: (await view()).version } as DeliveryEvent;
    await deliveryEvent(ctx, admin, offerId, input);
    return input;
  };
  const activate = async () => { for (const id of ps) await acceptOffer(ctx, id, offerId); };
  const inspect = async (includeFinal = true) => {
    await event({ type: "fees_approved" });
    for (const id of ps) {
      await event({ type: "inbound_label", traderId: id, carrier: "test-carrier", trackingNumber: `test-in-${id}`, instructions: "Synthetic intake instructions" });
      await event({ type: "received", traderId: id });
      if (includeFinal || id !== ps.at(-1)) await event({ type: "passed", traderId: id });
    }
  };
  const statuses = async () => (await ctx.db.selectFrom("listings").select("status").where("id", "in", [s.a1, s.b1, s.d1]).execute()).map((l) => l.status);
  return { ctx, s, offerId, admin, ps, view, event, activate, inspect, statuses };
}

describe("courier custody safety", () => {
  it("defaults off; a two-person offer cannot be accepted even by pilot traders", async () => {
    const t = await setup();
    const [a, b] = await Promise.all([trader(t.ctx, "Pair A"), trader(t.ctx, "Pair B")]);
    await configurePilot(t.ctx, [a.trader.id, b.trader.id, t.s.A]);
    const a1 = await publish(t.ctx, a.trader.id, "pair a"); const b1 = await publish(t.ctx, b.trader.id, "pair b");
    await setWants(t.ctx, a.trader.id, a1, { likes: [b1], request: "" });
    await setWants(t.ctx, b.trader.id, b1, { likes: [a1], request: "" });
    const pair = (await listOffersForTrader(t.ctx, a.trader.id, "open"))[0]!;
    expect(pair.delivery).toMatchObject({ mode: "unavailable", available: false });
    await expect(acceptOffer(t.ctx, a.trader.id, pair.id)).rejects.toMatchObject({ code: "delivery_unavailable" });
    t.ctx.config.custodyPilot = undefined;
    await expect(acceptOffer(t.ctx, t.s.A, t.offerId)).rejects.toMatchObject({ code: "delivery_unavailable" });
    expect(await t.statuses()).toEqual(["published", "published", "published"]);
    expect((await getOfferForTrader(t.ctx, t.s.A, t.offerId)).you.decision).toBe("pending");
    expect(loadConfig({}).custodyPilot).toBeUndefined();
  });

  it("requires a real finite-office pilot and rejects spoofed offices and changed terms", async () => {
    const t = await setup();
    const config = t.ctx.config.custodyPilot!;
    expect(() => custodyPilotSchema.parse({ ...config, pickupOffices: [] })).toThrow();
    expect(() => custodyPilotSchema.parse({ ...config, staffed: false })).toThrow();
    expect(() => custodyPilotSchema.parse({ ...config, pickupOffices: [...config.pickupOffices, ...config.pickupOffices] })).toThrow();
    expect(() => loadConfig({ SWAP_CUSTODY_PILOT: JSON.stringify(config) })).toThrow(/operators/);
    await expect(consentToDelivery(t.ctx, t.s.A, t.offerId, { ...testConsent(t.ctx), pickupOffice: { ...testConsent(t.ctx).pickupOffice, officeName: "Spoofed" } })).rejects.toMatchObject({ code: "pickup_office_unavailable" });
    t.ctx.config.custodyPilot!.fees = "Changed tariff";
    await expect(acceptOffer(t.ctx, t.s.A, t.offerId)).rejects.toMatchObject({ code: "terms_changed" });
    t.ctx.config.custodyPilot!.traderIds = [t.s.A, t.s.B, t.s.C];
    await expect(acceptOffer(t.ctx, t.s.A, t.offerId)).rejects.toMatchObject({ code: "delivery_unavailable" });
  });

  it("does not reserve until all consents and accepts, and locks accepted contact details", async () => {
    const t = await setup();
    await t.ctx.db.deleteFrom("custody_deliveries").where("offer_id", "=", t.offerId).execute();
    await expect(acceptOffer(t.ctx, t.s.A, t.offerId)).rejects.toMatchObject({ code: "delivery_consent_required" });
    await consentToDelivery(t.ctx, t.s.A, t.offerId, testConsent(t.ctx));
    await acceptOffer(t.ctx, t.s.A, t.offerId);
    expect(await t.statuses()).toEqual(["published", "published", "published"]);
    await expect(consentToDelivery(t.ctx, t.s.A, t.offerId, { ...testConsent(t.ctx), phone: "changed" })).rejects.toMatchObject({ code: "consent_locked" });
    for (const id of [t.s.D, t.s.B]) { await consentToDelivery(t.ctx, id, t.offerId, testConsent(t.ctx)); await acceptOffer(t.ctx, id, t.offerId); }
    expect(await t.statuses()).toEqual(["reserved", "reserved", "reserved"]);
    const response = await getOfferForTrader(t.ctx, t.s.A, t.offerId);
    expect(response.delivery).toMatchObject({ phase: "collecting", canCancel: false });
    expect(response.handover?.codeToShare).toBeUndefined();
  });

  it("gates physical events behind actual configured admin auth; user codes/meetup cannot bypass custody", async () => {
    const t = await setup(); await t.activate();
    await expect(deliveryEvent(t.ctx, t.s.A, t.offerId, { eventId: randomUUID(), expectedVersion: (await t.view()).version, type: "release", note: "spoof" })).rejects.toMatchObject({ status: 403 });
    await expect(confirmReceived(t.ctx, t.s.A, t.offerId, "0000")).rejects.toMatchObject({ code: "delivery_managed" });
    await expect(setHandover(t.ctx, t.s.A, t.offerId, { method: "meetup", place: "unsafe", at: "2030-01-01T00:00:00Z" })).rejects.toMatchObject({ code: "delivery_managed" });
    const app = await buildApp(t.ctx);
    try {
      const url = `/admin/offers/${t.offerId}/delivery/events`;
      const payload = { eventId: randomUUID(), expectedVersion: (await t.view()).version, type: "received", traderId: t.s.A, note: "spoof" };
      expect((await app.inject({ method: "POST", url, payload })).statusCode).toBe(401);
      expect((await app.inject({ method: "POST", url, payload, headers: { authorization: `Bearer ${t.s.accounts[0]!.token}` } })).statusCode).toBe(403);
      expect((await app.inject({ method: "GET", url: `/admin/offers/${t.offerId}/delivery`, headers: { authorization: `Bearer ${t.s.operator.token}` } })).statusCode).toBe(200);
    } finally { await app.close(); }
  });

  it("enforces tariff approval, physical receipt and every inspected parcel before release", async () => {
    const t = await setup(); await t.activate();
    await expect(t.event({ type: "inbound_label", traderId: t.s.A, carrier: "test", trackingNumber: "test", instructions: "test" })).rejects.toMatchObject({ code: "delivery_transition_invalid" });
    await expect(t.event({ type: "release" })).rejects.toMatchObject({ code: "delivery_transition_invalid" });
    await expect(t.event({ type: "passed", traderId: t.s.A })).rejects.toMatchObject({ code: "delivery_transition_invalid" });
    await t.inspect(false);
    await expect(t.event({ type: "release" })).rejects.toMatchObject({ code: "delivery_transition_invalid" });
    await t.event({ type: "passed", traderId: t.ps.at(-1) });
    const before = await getOfferForTrader(t.ctx, t.s.A, t.offerId);
    expect(JSON.stringify(before)).not.toContain("test-phone");
    expect(JSON.stringify(before)).not.toContain("test-in-" + t.s.D); // private inbound tracking
    await t.event({ type: "release" });
    expect((await t.view()).phase).toBe("released");
    expect(await t.statuses()).toEqual(["reserved", "reserved", "reserved"]);
    for (const id of t.ps) await t.event({ type: "outbound", traderId: id, carrier: "test-carrier", trackingNumber: `test-out-${id}`, instructions: "Synthetic pickup instructions" });
    await t.event({ type: "delivered", traderId: t.s.A });
    expect(await t.statuses()).toEqual(["reserved", "reserved", "reserved"]);
    await t.event({ type: "delivered", traderId: t.s.D });
    await t.event({ type: "delivered", traderId: t.s.B });
    expect(await t.statuses()).toEqual(["reserved", "reserved", "reserved"]);
    for (const id of t.ps) await acknowledgeDelivery(t.ctx, id, t.offerId);
    expect(await t.statuses()).toEqual(["swapped", "swapped", "swapped"]);
    expect((await t.view()).consents[t.s.A]!.phone).toBe("");
    await reportDeliveryProblem(t.ctx, t.s.A, t.offerId, "Test post-completion concern");
    expect((await t.view()).issueReason).toContain("post-completion");
    expect((await t.view()).phase).toBe("completed");
  });

  it("keeps reservations during late intake/returns and frees only after every verified return", async () => {
    const t = await setup(); await t.activate();
    await t.event({ type: "fees_approved" });
    for (const id of [t.s.A, t.s.D]) await t.event({ type: "inbound_label", traderId: id, carrier: "test", trackingNumber: `test-${id}`, instructions: "test" });
    await t.event({ type: "received", traderId: t.s.A });
    await t.event({ type: "issue", note: "Failed test inspection / no show" });
    await expect(cancelConfirmedOffer(t.ctx, t.s.A, t.offerId)).rejects.toMatchObject({ code: "cannot_cancel" });
    await expect(withdrawListing(t.ctx, t.s.A, t.s.a1)).rejects.toMatchObject({ code: "invalid_state" });
    await expect(t.event({ type: "release" })).rejects.toMatchObject({ code: "delivery_transition_invalid" });
    await expect(t.event({ type: "return_label", traderId: t.s.D, carrier: "test", trackingNumber: "return-d", instructions: "test" })).rejects.toMatchObject({ code: "delivery_transition_invalid" });
    await t.event({ type: "received", traderId: t.s.D }); // late inbound safely held for return
    await t.event({ type: "not_sent", traderId: t.s.B });
    for (const id of [t.s.A, t.s.D]) {
      await t.event({ type: "return_label", traderId: id, carrier: "test", trackingNumber: `test-return-${id}`, instructions: "Return to original owner's consented pickup office" });
      if (id === t.s.D) expect(await t.statuses()).toEqual(["reserved", "reserved", "reserved"]);
      await t.event({ type: "returned", traderId: id });
    }
    expect((await t.view()).phase).toBe("returned");
    expect(await t.statuses()).toEqual(["published", "published", "published"]);
    expect((await getOfferForTrader(t.ctx, t.s.A, t.offerId)).delivery.you?.giveParcel?.trackingNumber).toContain("test-return-");
  });

  it("audits idempotent retries, rejects stale/conflicting commands and prevents event edits", async () => {
    const t = await setup(); await t.activate();
    const command = await t.event({ type: "fees_approved" });
    const v = (await t.view()).version;
    await deliveryEvent(t.ctx, t.admin, t.offerId, command);
    expect((await t.view()).version).toBe(v);
    await expect(deliveryEvent(t.ctx, t.admin, t.offerId, { ...command, note: "changed" })).rejects.toMatchObject({ code: "event_id_reused" });
    await expect(deliveryEvent(t.ctx, t.admin, t.offerId, { ...command, eventId: randomUUID() })).rejects.toMatchObject({ code: "delivery_version_conflict" });
    await expect(t.ctx.db.updateTable("custody_events").set({ type: "tampered" }).where("event_id", "=", command.eventId).execute()).rejects.toThrow(/append-only/);
    await expect(t.ctx.db.deleteFrom("custody_events").where("event_id", "=", command.eventId).execute()).rejects.toThrow(/append-only/);
  });

  it("serializes concurrent issue and release; a participant report always stops subsequent dispatch", async () => {
    const t = await setup(); await t.activate(); await t.inspect();
    const expectedVersion = (await t.view()).version;
    const commands = ["release", "issue"].map((type) => ({ type, note: "test concurrent evidence", eventId: randomUUID(), expectedVersion }) as DeliveryEvent);
    const results = await Promise.allSettled(commands.map((command) => deliveryEvent(t.ctx, t.admin, t.offerId, command)));
    expect(results.filter((r) => r.status === "fulfilled")).toHaveLength(1);
    expect((results.find((r) => r.status === "rejected") as PromiseRejectedResult).reason).toMatchObject({ code: "delivery_version_conflict" });
    await reportDeliveryProblem(t.ctx, t.s.A, t.offerId, "Private safety concern");
    expect((await t.view()).phase).toBe("returning");
    await expect(t.event({ type: "outbound", traderId: t.s.A, carrier: "test", trackingNumber: "test", instructions: "test" })).rejects.toMatchObject({ code: "delivery_transition_invalid" });
    expect(JSON.stringify(await getOfferForTrader(t.ctx, t.s.B, t.offerId))).not.toContain("Private safety concern");
    expect(await t.statuses()).toEqual(["reserved", "reserved", "reserved"]);
  });

  it("deadline blocks release immediately and recovers independently of matching or active UI", async () => {
    const t = await setup(); await t.activate(); await t.inspect();
    const deadline = (await t.view()).intakeDeadlineAt!;
    t.ctx.clock = () => new Date(new Date(deadline).getTime() + 1);
    await expect(t.event({ type: "release" })).rejects.toMatchObject({ code: "intake_overdue" });
    t.ctx.config.custodyPilot = undefined; // shutdown must not hide active recovery
    expect((await getOfferForTrader(t.ctx, t.s.A, t.offerId)).delivery.mode).toBe("custody_hub");
    expect(await expireCustodyDeadlines(t.ctx)).toBe(1);
    expect(await expireCustodyDeadlines(t.ctx)).toBe(0);
    expect((await t.view()).phase).toBe("returning");
    expect(await t.statuses()).toEqual(["reserved", "reserved", "reserved"]);
    expect((await t.view()).events.some((e) => e.type === "deadline" && e.actor_id === null)).toBe(true);
  });

  it("post-dispatch problems freeze remaining dispatch and require physical recovery before tracked returns", async () => {
    const t = await setup(); await t.activate(); await t.inspect(); await t.event({ type: "release" });
    await t.event({ type: "outbound", traderId: t.s.A, carrier: "test", trackingNumber: "test-out", instructions: "test" });
    await reportDeliveryProblem(t.ctx, t.s.B, t.offerId, "Test transit issue");
    expect((await t.view()).phase).toBe("exception");
    await expect(t.event({ type: "outbound", traderId: t.s.D, carrier: "test", trackingNumber: "test-out", instructions: "test" })).rejects.toMatchObject({ code: "delivery_transition_invalid" });
    await expect(t.event({ type: "return_label", traderId: t.s.A, carrier: "test", trackingNumber: "test-return", instructions: "test" })).rejects.toMatchObject({ code: "delivery_transition_invalid" });
    await t.event({ type: "recovered", traderId: t.s.A });
    expect((await t.view()).phase).toBe("returning");
    expect(await t.statuses()).toEqual(["reserved", "reserved", "reserved"]);
  });
  it("cleans private consent contacts when an open offer declines, expires or loses a reservation race", async () => {
    const declined = await setup();
    await declineOffer(declined.ctx, declined.s.A, declined.offerId);
    expect(await declined.ctx.db.selectFrom("custody_deliveries").select("offer_id").where("offer_id", "=", declined.offerId).executeTakeFirst()).toBeUndefined();
    expect((await declined.ctx.db.selectFrom("custody_events").select("request_json").where("offer_id", "=", declined.offerId).execute()).every((e) => !e.request_json.includes("test-phone"))).toBe(true);
    const expired = await setup();
    await expired.ctx.db.updateTable("offers").set({ expires_at: "2000-01-01T00:00:00Z" }).where("id", "=", expired.offerId).execute();
    await expireDueOffers(expired.ctx);
    expect(await expired.ctx.db.selectFrom("custody_deliveries").select("offer_id").where("offer_id", "=", expired.offerId).executeTakeFirst()).toBeUndefined();
    const canceled = await setup();
    await canceled.activate();
    expect(await canceled.ctx.db.selectFrom("custody_deliveries").select("offer_id").where("offer_id", "=", canceled.s.withC).executeTakeFirst()).toBeUndefined();
  });

  it("requires a complete paid/waived fee ledger within the consented per-person cap", async () => {
    const t = await setup(); await t.activate();
    await expect(t.event({ type: "fees_approved", payments: [] })).rejects.toMatchObject({ code: "delivery_transition_invalid" });
    await expect(t.event({ type: "fees_approved", payments: t.ps.map((traderId) => ({ traderId, basis: "paid", reference: "Synthetic receipt", amount: 13, currency: "EUR" })) })).rejects.toMatchObject({ code: "delivery_transition_invalid" });
    await t.event({ type: "fees_approved", payments: t.ps.map((traderId) => ({ traderId, basis: "paid", reference: "Synthetic receipt for fixed tariff", amount: 12, currency: "EUR" })) });
    expect((await t.view()).feesApprovedAt).toBeTruthy();
  });

  it("recipient acknowledgements cannot precede physical delivery or bypass a report freeze", async () => {
    const t = await setup(); await t.activate();
    await expect(acknowledgeDelivery(t.ctx, t.s.A, t.offerId)).rejects.toMatchObject({ code: "delivery_not_received" });
    await t.inspect(); await t.event({ type: "release" });
    for (const id of t.ps) await t.event({ type: "outbound", traderId: id, carrier: "test", trackingNumber: `test-${id}`, instructions: "test" });
    await t.event({ type: "delivered", traderId: t.s.D }); // A receives D's item
    expect((await getOfferForTrader(t.ctx, t.s.A, t.offerId)).delivery.you).toMatchObject({ canAcknowledge: true, receiptAcknowledged: false });
    await acknowledgeDelivery(t.ctx, t.s.A, t.offerId);
    await acknowledgeDelivery(t.ctx, t.s.A, t.offerId); // idempotent
    expect((await getOfferForTrader(t.ctx, t.s.A, t.offerId)).delivery.you).toMatchObject({ canAcknowledge: false, receiptAcknowledged: true });
    await reportDeliveryProblem(t.ctx, t.s.B, t.offerId, "Synthetic missing parcel report");
    await expect(acknowledgeDelivery(t.ctx, t.s.B, t.offerId)).rejects.toMatchObject({ code: "delivery_not_received" });
    expect(await t.statuses()).toEqual(["reserved", "reserved", "reserved"]);
  });

  it("does not turn successfully dispatched parcels into a no-show when awaiting acknowledgements", async () => {
    const t = await setup(); await t.activate(); await t.inspect(); await t.event({ type: "release" });
    for (const id of t.ps) await t.event({ type: "outbound", traderId: id, carrier: "test", trackingNumber: `test-${id}`, instructions: "test" });
    const deadline = (await t.view()).intakeDeadlineAt!;
    t.ctx.clock = () => new Date(new Date(deadline).getTime() + 1);
    expect(await expireCustodyDeadlines(t.ctx)).toBe(0);
    expect((await t.view()).phase).toBe("released");
    await t.event({ type: "delivered", traderId: t.s.D });
    await acknowledgeDelivery(t.ctx, t.s.A, t.offerId);
  });

  it.each([4, 5])("supports a consented %i-person pilot and never reserves while the hub is off", async (size) => {
    const ctx = await makeCtx(); contexts.push(ctx);
    const accounts = await Promise.all(Array.from({ length: size }, (_, i) => trader(ctx, `Synthetic trader ${i}`)));
    const ids = accounts.map((a) => a.trader.id);
    const listings = await Promise.all(ids.map((id, i) => publish(ctx, id, `Synthetic ring item ${i}`)));
    for (let i = 0; i < size; i++) await setWants(ctx, ids[i]!, listings[i]!, { likes: [listings[(i + 1) % size]!], request: "" });
    const offer = (await listOffersForTrader(ctx, ids[0]!, "open"))[0]!;
    expect(offer.size).toBe(size);
    await expect(acceptOffer(ctx, ids[0]!, offer.id)).rejects.toMatchObject({ code: "delivery_unavailable" });
    await configurePilot(ctx, ids);
    for (const id of ids) { await consentToDelivery(ctx, id, offer.id, testConsent(ctx)); await acceptOffer(ctx, id, offer.id); }
    expect((await getOfferForTrader(ctx, ids[0]!, offer.id)).delivery).toMatchObject({ mode: "custody_hub", phase: "collecting", consentedCount: size });
    expect((await ctx.db.selectFrom("listings").select("id").where("id", "in", listings).where("status", "=", "reserved").execute())).toHaveLength(size);
  });

  it("keeps historical confirmed but unarranged offers cancelable even with an enabled pilot", async () => {
    const t = await setup();
    await t.ctx.db.deleteFrom("custody_deliveries").where("offer_id", "=", t.offerId).execute();
    await t.ctx.db.updateTable("offers").set({ status: "confirmed" }).where("id", "=", t.offerId).execute();
    await t.ctx.db.updateTable("listings").set({ status: "reserved" }).where("id", "in", [t.s.a1, t.s.b1, t.s.d1]).execute();
    expect((await getOfferForTrader(t.ctx, t.s.A, t.offerId)).delivery).toMatchObject({ mode: "unavailable", canCancel: true });
    await cancelConfirmedOffer(t.ctx, t.s.A, t.offerId);
    expect(await t.statuses()).toEqual(["published", "published", "published"]);
  });

});
