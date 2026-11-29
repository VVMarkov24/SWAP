import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { fileURLToPath } from "node:url";
import { randomUUID } from "node:crypto";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { AppContext } from "../src/context";
import { loadConfig } from "../src/config";
import { buildApp } from "../src/http/app";
import { generateAllOptions } from "../src/matching/engine";
import type { Option } from "../src/matching/types";
import { loadGraph, refreshMarketplace, runGlobal, selectAssignment } from "../src/services/matching";
import { createOfferFromOption, acceptOffer, cancelConfirmedOffer, getOfferForTrader, listOffersForTrader } from "../src/services/offers";
import { consentToDelivery, deliveryEvent, operatorDelivery } from "../src/services/delivery";
import { getAccountWants, getCourierProfile, setAccountWants, setCourierProfile } from "../src/services/preferences";
import { setWants } from "../src/services/listings";
import { makeCtx, publish, trader } from "./helpers/fixtures";
import { configurePilot, sharedCustody, TEST_OFFICE, testConsent } from "./helpers/custody";

const contexts: AppContext[] = [];
afterEach(async () => { vi.restoreAllMocks(); for (const ctx of contexts.splice(0)) await ctx.db.destroy(); });
async function setup() {
  const ctx = await makeCtx(); contexts.push(ctx);
  const accounts = await Promise.all(["A", "B", "C"].map((n) => trader(ctx, n)));
  const ids = accounts.map((a) => a.trader.id);
  const operator = await configurePilot(ctx, ids);
  ctx.config.custodyPilot!.traderIds = [];
  const listings = await Promise.all(ids.map((id, i) => publish(ctx, id, `Ring item ${i}`, i === 0 ? [1, 2] : [900, 1000])));
  for (let i = 0; i < 3; i++) await setAccountWants(ctx, ids[i]!, { likes: [listings[(i + 1) % 3]!], request: "" });
  const [offer] = await listOffersForTrader(ctx, ids[0]!, "open");
  return { ctx, accounts, ids, listings, operator: operator.trader.id, offer: offer! };
}
async function acceptAll(t: Awaited<ReturnType<typeof setup>>) {
  for (const id of t.ids) { await consentToDelivery(t.ctx, id, t.offer.id, testConsent(t.ctx)); await acceptOffer(t.ctx, id, t.offer.id); }
}

describe("C4 courier trade path", () => {
  it("keeps production custody off by default and limits synthetic config to explicit development/test", () => {
    expect(loadConfig({}).custodyPilot).toBeUndefined();
    for (const NODE_ENV of ["production", "", "staging"]) expect(() => loadConfig({ NODE_ENV, SWAP_DEMO_COURIER: "true" })).toThrow(/development or test/);
    const demo = loadConfig({ NODE_ENV: "development", SWAP_DEMO_COURIER: "true" });
    expect(demo.custodyPilot?.hubAddress).toContain("DO NOT SEND PARCELS");
    expect(demo.adminTraderIds).toEqual([]);
    expect(() => loadConfig({ SWAP_CUSTODY_PILOT: JSON.stringify(demo.custodyPilot) })).toThrow(/operators/);
  });

  it("an empty allowlist permits eligible traders only on a fully configured pilot; explicit picks ignore value gaps", async () => {
    const t = await setup();
    expect(t.offer).toMatchObject({ size: 3, delivery: { available: true } });
    expect(t.offer.valueFairness.maxValueGap).toBeDefined();
    t.ctx.config.custodyPilot = undefined;
    await runGlobal(t.ctx);
    expect(await listOffersForTrader(t.ctx, t.ids[0]!, "open")).toEqual([]);
    expect((await t.ctx.db.selectFrom("listings").select("status").execute()).every((l) => l.status === "published")).toBe(true);
  });

  it("keeps three-person options when pairs exist and prefers them over four/five at equal coverage", () => {
    const graph = { nodes: ["a", "b", "c", "d"].map((id) => ({ id, ownerId: id })), likes: new Map([["a", ["b", "d"]], ["b", ["c"]], ["c", ["a"]], ["d", ["a"]]]) };
    const cfg = loadConfig({}).match;
    expect(generateAllOptions(graph, cfg).options.map((o) => o.size)).toEqual([3]);
    const option = (ids: string[]): Option => ({ signature: ids.join(">"), size: ids.length, nodeIds: ids, participantIds: ids, legs: [], maxValueGap: null, unestimatedLegs: 0 });
    const triples = [option(["a", "b", "c"]), option(["d", "e", "f"])];
    expect(selectAssignment([option(["a", "b", "d", "e"]), ...triples])).toEqual(triples);
    // Greedy first takes ABC, but global assignment must pick ADE + BCF and cover six people.
    const best = selectAssignment([option(["a", "b", "c"]), option(["a", "d", "e"]), option(["b", "c", "f"])]);
    expect(best.flatMap((o) => o.participantIds)).toHaveLength(6);
    expect(selectAssignment(Array.from({ length: 1000 }, (_, i) => option(["a", `b${i}`, `c${i}`])))).toHaveLength(1);
  });

  it("atomically prevents overlapping offers and cleans duplicate historical open rows", async () => {
    const ctx = await makeCtx(); contexts.push(ctx);
    const s = await sharedCustody(ctx);
    const options = generateAllOptions(await loadGraph(ctx), { ...ctx.config.match, minCycleLength: 3 }).options;
    await ctx.db.updateTable("offers").set({ status: "canceled" }).where("status", "=", "open").execute();
    const ids = await Promise.all(options.map((o) => createOfferFromOption(ctx, o)));
    expect(ids.filter(Boolean)).toHaveLength(1);
    const current = await ctx.db.selectFrom("offer_participants").innerJoin("offers", "offers.id", "offer_participants.offer_id").select("give_listing_id").where("offers.status", "=", "open").execute();
    expect(new Set(current.map((p) => p.give_listing_id)).size).toBe(current.length);
    const other = await makeCtx(); contexts.push(other);
    const legacy = await sharedCustody(other);
    await runGlobal(other);
    expect(await listOffersForTrader(other, legacy.A, "open")).toHaveLength(1);
  });

  it("enforces one open offer per item across separate server processes", async () => {
    const ctx = await makeCtx(); contexts.push(ctx);
    const s = await sharedCustody(ctx);
    const options = generateAllOptions(await loadGraph(ctx), { ...ctx.config.match, minCycleLength: 3 }).options;
    await ctx.db.updateTable("offers").set({ status: "canceled" }).where("status", "=", "open").execute();
    const start = String(Date.now() + 1200);
    const run = promisify(execFile);
    const results = await Promise.all(options.map((option) => run(process.execPath, ["--import", "tsx", fileURLToPath(new URL("./helpers/create-offer-worker.ts", import.meta.url)), ctx.config.databaseUrl, JSON.stringify(ctx.config.custodyPilot), ctx.config.adminTraderIds.join(","), JSON.stringify(option), start], { timeout: 20_000 })));
    expect(results.map((r) => JSON.parse(r.stdout.trim())).filter(Boolean)).toHaveLength(1);
    expect(await listOffersForTrader(ctx, s.A, "open")).toHaveLength(1);
  });

  it("does not create or reserve while the automatic check is pending, and terminal unavailable checks unblock matching", async () => {
    const t = await setup();
    const options = generateAllOptions(await loadGraph(t.ctx), t.ctx.config.match).options;
    const now = t.ctx.clock().toISOString();
    await t.ctx.db.insertInto("valuation_jobs").values({ id: randomUUID(), listing_id: t.listings[0]!, listing_version: 1, status: "queued", attempts: 0, run_after: now, last_error: null, created_at: now, updated_at: now }).execute();
    for (const id of t.ids) await consentToDelivery(t.ctx, id, t.offer.id, testConsent(t.ctx));
    // An old invitation must also fail before reservation, even if no sweep has yet run.
    await t.ctx.db.updateTable("offer_participants").set({ decision: "accepted" }).where("offer_id", "=", t.offer.id).where("trader_id", "in", t.ids.slice(0, 2)).execute();
    await expect(acceptOffer(t.ctx, t.ids[2]!, t.offer.id)).rejects.toMatchObject({ code: "listing_check_pending" });
    expect((await loadGraph(t.ctx)).nodes).toHaveLength(2);
    expect(await createOfferFromOption(t.ctx, options[0]!)).toBeNull();
    await t.ctx.db.updateTable("valuation_jobs").set({ status: "failed" }).where("listing_id", "=", t.listings[0]!).execute();
    await runGlobal(t.ctx);
    expect(await listOffersForTrader(t.ctx, t.ids[0]!, "open")).toHaveLength(1);
  });

  it("returns persisted account picks as JSON and round-trips ordinary special characters", async () => {
    const ctx = await makeCtx(); contexts.push(ctx);
    const account = await trader(ctx, "Reader");
    const app = await buildApp(ctx);
    const headers = { authorization: `Bearer ${account.token}` };
    const request = 'Books & games — “collector’s” editions < 50€';
    try {
      const saved = await app.inject({ method: "PUT", url: "/me/wants", headers, payload: { likes: [], request: `  ${request}  ` } });
      expect(saved.statusCode).toBe(200);
      expect(saved.headers["content-type"]).toBe("application/json; charset=utf-8");
      expect(saved.headers["x-content-type-options"]).toBe("nosniff");
      expect(saved.json()).toEqual({ likes: [], request });
      expect((await app.inject({ url: "/me/wants", headers })).json()).toEqual(saved.json());
      expect(await getAccountWants(ctx, account.trader.id)).toEqual(saved.json());
    } finally { await app.close(); }
  });

  it("stores ranked account picks before any listing and serves private canonical courier details for reuse", async () => {
    const ctx = await makeCtx(); contexts.push(ctx);
    const a = await trader(ctx, "New trader"), b = await trader(ctx, "Owner");
    await configurePilot(ctx, [a.trader.id, b.trader.id, randomUUID()]);
    const item = await publish(ctx, b.trader.id, "Interesting item");
    const app = await buildApp(ctx);
    const headers = { authorization: `Bearer ${a.token}` };
    try {
      const wants = { likes: [item], request: "For my future item" };
      expect((await app.inject({ method: "PUT", url: "/me/wants", headers, payload: wants })).json()).toEqual(wants);
      expect(await getAccountWants(ctx, a.trader.id)).toEqual(wants);
      const profile = { contactName: "Private Name", phone: "private-phone", pickupOffice: TEST_OFFICE };
      expect((await app.inject({ method: "PUT", url: "/me/courier-profile", headers, payload: profile })).statusCode).toBe(200);
      expect((await getCourierProfile(ctx, a.trader.id)).profile).toEqual(profile);
      expect((await getCourierProfile(ctx, b.trader.id)).profile).toBeNull();
      await expect(setCourierProfile(ctx, a.trader.id, { ...profile, pickupOffice: { ...TEST_OFFICE, officeName: "Spoof" } })).rejects.toMatchObject({ code: "pickup_office_unavailable" });
      expect((await app.inject({ url: `/listings/${item}`, headers })).body).not.toContain("private-phone");
      const interest = await app.inject({ url: "/me/interests", headers: { authorization: `Bearer ${b.token}` } });
      expect(interest.json()).toMatchObject({ items: [{ listing: { id: item }, count: 1, offerIds: [] }] });
    } finally { await app.close(); }
  });

  it("reuses the saved profile without exposing peer contacts or silently refreshing accepted consents", async () => {
    const t = await setup();
    const profile = { contactName: "Private Name", phone: "private-phone", pickupOffice: TEST_OFFICE };
    await setCourierProfile(t.ctx, t.ids[0]!, profile);
    await consentToDelivery(t.ctx, t.ids[0]!, t.offer.id, { termsVersion: t.ctx.config.custodyPilot!.version });
    const peer = await getOfferForTrader(t.ctx, t.ids[1]!, t.offer.id);
    expect(JSON.stringify(peer)).not.toContain("private-phone");
    await acceptOffer(t.ctx, t.ids[0]!, t.offer.id);
    await setCourierProfile(t.ctx, t.ids[0]!, { ...profile, phone: "changed-phone" });
    await expect(consentToDelivery(t.ctx, t.ids[0]!, t.offer.id, { termsVersion: t.ctx.config.custodyPilot!.version })).rejects.toMatchObject({ code: "consent_locked" });
    const state = await operatorDelivery(t.ctx, t.operator, t.offer.id);
    expect(JSON.stringify(state)).toContain("private-phone");
  });

  it("permits cancellation only before parcels move and gives the canceling account a 24h cooldown", async () => {
    const t = await setup(); await acceptAll(t);
    await cancelConfirmedOffer(t.ctx, t.ids[0]!, t.offer.id);
    expect((await getOfferForTrader(t.ctx, t.ids[0]!, t.offer.id)).status).toBe("canceled");
    expect(await listOffersForTrader(t.ctx, t.ids[1]!, "open")).toEqual([]);
    const pref = await t.ctx.db.selectFrom("trader_preferences").select("cooldown_until").where("trader_id", "=", t.ids[0]!).executeTakeFirstOrThrow();
    expect(Date.parse(pref.cooldown_until!) - t.ctx.clock().getTime()).toBeGreaterThan(23 * 3_600_000);
    const moving = await setup(); await acceptAll(moving);
    let snapshot = await operatorDelivery(moving.ctx, moving.operator, moving.offer.id);
    await deliveryEvent(moving.ctx, moving.operator, moving.offer.id, { type: "fees_approved", eventId: randomUUID(), expectedVersion: snapshot.version, note: "Synthetic fee waivers", payments: moving.ids.map((traderId) => ({ traderId, basis: "waived", reference: "Synthetic waiver evidence", amount: 0, currency: "EUR" })) });
    snapshot = await operatorDelivery(moving.ctx, moving.operator, moving.offer.id);
    await deliveryEvent(moving.ctx, moving.operator, moving.offer.id, { type: "inbound_label", eventId: randomUUID(), expectedVersion: snapshot.version, note: "Synthetic label evidence", traderId: moving.ids[0]!, carrier: "test", trackingNumber: "test-in", instructions: "Synthetic intake" });
    await expect(cancelConfirmedOffer(moving.ctx, moving.ids[0]!, moving.offer.id)).rejects.toMatchObject({ code: "cannot_cancel" });
    expect((await moving.ctx.db.selectFrom("listings").select("status").execute()).every((l) => l.status === "reserved")).toBe(true);
  });

  it("coalesces mutation bursts and promptly refreshes without the 60-second sweep", async () => {
    const t = await setup();
    const spy = vi.spyOn(t.ctx.db, "selectFrom");
    await runGlobal(t.ctx);
    const oneRun = spy.mock.calls.length; spy.mockClear();
    await Promise.all(Array.from({ length: 20 }, () => refreshMarketplace(t.ctx)));
    expect(spy.mock.calls.length).toBe(oneRun);
    expect(await listOffersForTrader(t.ctx, t.ids[0]!, "open")).toHaveLength(1);
  });
});
