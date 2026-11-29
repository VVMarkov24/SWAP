import { randomUUID } from "node:crypto";
import { mkdir, writeFile, access } from "node:fs/promises";
import { dirname, join } from "node:path";
import { afterEach, describe, expect, it } from "vitest";
import type { AppContext } from "../src/context";
import { newId } from "../src/context";
import { buildApp } from "../src/http/app";
import { loadConfig } from "../src/config";
import { SqliteDailyLedger } from "../src/valuation/spend-ledger";
import { createContext } from "../src/bootstrap";
import { setAccountWants } from "../src/services/preferences";
import { acceptOffer, createOfferFromOption, getOfferForTrader, listOffersForTrader } from "../src/services/offers";
import { consentToDelivery, deliveryEvent, operatorDelivery, type DeliveryEvent } from "../src/services/delivery";
import { loadGraph, previewOptions, runGlobal } from "../src/services/matching";
import { generateAllOptions } from "../src/matching/engine";
import { finalizePendingDeletions } from "../src/services/trust";
import { linkVerifiedIdentity, type VerifiedAccountIdentity } from "../src/services/accounts";
import { makeCtx, publish, trader, tmpDir } from "./helpers/fixtures";
import { configurePilot, testConsent } from "./helpers/custody";
const contexts: AppContext[] = [];
afterEach(async () => { for (const ctx of contexts.splice(0)) { ctx.spendLedger?.close(); await ctx.db.destroy(); } });
const headers = (token: string) => ({ authorization: `Bearer ${token}` });
const adminKey = "test-only-moderation-service-key-00000";
async function setup(size = 3) {
  const ctx = await makeCtx(); contexts.push(ctx); ctx.config.adminApiKey = adminKey;
  const accounts = await Promise.all(Array.from({ length: size }, (_, i) => trader(ctx, `Private trader ${i}`)));
  const ids = accounts.map((a) => a.trader.id); const operator = await configurePilot(ctx, ids);
  const listings = await Promise.all(ids.map((id, i) => publish(ctx, id, `Private item ${i}`)));
  for (let i = 0; i < size; i++) await setAccountWants(ctx, ids[i]!, { likes: [listings[(i + 1) % size]!], request: "" });
  return { ctx, accounts, ids, operator, listings, offer: (await listOffersForTrader(ctx, ids[0]!, "open"))[0]! };
}
async function activate(t: Awaited<ReturnType<typeof setup>>) {
  for (const id of t.ids) { await consentToDelivery(t.ctx, id, t.offer.id, testConsent(t.ctx)); await acceptOffer(t.ctx, id, t.offer.id); }
}
async function event(t: Awaited<ReturnType<typeof setup>>, input: Record<string, unknown>) {
  const view = await operatorDelivery(t.ctx, t.operator.trader.id, t.offer.id);
  await deliveryEvent(t.ctx, t.operator.trader.id, t.offer.id, { ...input, eventId: randomUUID(), expectedVersion: view.version, note: "Synthetic test evidence" } as DeliveryEvent);
}
describe("C7 trust API", () => {
  it("authenticates, validates and deduplicates reports with independent PII-minimal admin access", async () => {
    const t = await setup(); const app = await buildApp(t.ctx);
    try {
      const request = { method: "POST" as const, url: `/listings/${t.listings[1]}/reports`, headers: headers(t.accounts[0]!.token), payload: { reason: "Unsafe content" } };
      expect((await app.inject({ ...request, headers: {} })).statusCode).toBe(401);
      expect((await app.inject({ ...request, payload: { reason: " " } })).statusCode).toBe(400);
      const first = await app.inject(request); expect(first.statusCode).toBe(202); expect((await app.inject(request)).json()).toEqual(first.json());
      expect((await app.inject({ ...request, url: `/traders/${t.ids[1]}/reports` })).statusCode).toBe(202);
      for (const token of [t.operator.token, t.ctx.config.operatorApiKey!]) expect((await app.inject({ url: "/admin/reports", headers: headers(token) })).statusCode).toBe(401);
      const admin = await app.inject({ url: "/admin/reports", headers: headers(adminKey) });
      expect(admin.statusCode).toBe(200); expect(admin.json().items).toHaveLength(2); expect(admin.body).not.toContain("Private trader"); expect(admin.body).not.toContain("test-phone");
      expect((await app.inject({ ...request, url: `/traders/${t.ids[0]}/reports` })).statusCode).toBe(404);
    } finally { await app.close(); }
  });
  it("blocks non-adjacent cycle members, hides both directions, cancels open only and rejects stale options", async () => {
    const t = await setup(4); const app = await buildApp(t.ctx);
    const stale = generateAllOptions(await loadGraph(t.ctx), { ...t.ctx.config.match, minCycleLength: 3 }).options[0]!;
    try {
      const block = { method: "PUT" as const, url: `/me/blocks/${t.ids[2]}`, headers: headers(t.accounts[0]!.token), payload: {} };
      expect((await app.inject(block)).statusCode).toBe(204); expect((await app.inject(block)).statusCode).toBe(204);
      expect((await getOfferForTrader(t.ctx, t.ids[0]!, t.offer.id)).status).toBe("canceled"); expect(await createOfferFromOption(t.ctx, stale)).toBeNull();
      expect((await previewOptions(t.ctx, t.ids[0]!)).options).toEqual([]); await runGlobal(t.ctx); expect(await listOffersForTrader(t.ctx, t.ids[0]!, "open")).toEqual([]);
      for (const [viewer, target] of [[0, 2], [2, 0]] as const) {
        const auth = headers(t.accounts[viewer]!.token);
        const list = await app.inject({ url: "/listings?limit=1", headers: auth }); expect(list.statusCode).toBe(200);
        expect(list.json().items.every((i: { owner: { id: string } }) => i.owner.id !== t.ids[target])).toBe(true);
        expect((await app.inject({ url: `/listings/${t.listings[target]}`, headers: auth })).statusCode).toBe(404);
        const media = await t.ctx.db.selectFrom("media").select("id").where("listing_id", "=", t.listings[target]!).executeTakeFirstOrThrow();
        expect((await app.inject({ url: `/media/${media.id}`, headers: auth })).statusCode).toBe(404);
      }
      expect((await app.inject({ method: "POST", url: `/traders/${t.ids[2]}/reports`, headers: block.headers, payload: { reason: "Prior proposal abuse" } })).statusCode).toBe(202);
      expect((await app.inject({ method: "DELETE", url: block.url, headers: block.headers })).statusCode).toBe(204);
      await runGlobal(t.ctx); expect(await listOffersForTrader(t.ctx, t.ids[0]!, "open")).toHaveLength(1);
    } finally { await app.close(); }
  });
  it("hides and suspends with scoped service auth, retaining the separate operator custody workflow", async () => {
    const t = await setup(); const app = await buildApp(t.ctx);
    try {
      const hide = { method: "POST" as const, url: `/admin/listings/${t.listings[1]}/hide`, payload: { hidden: true } };
      expect((await app.inject({ ...hide, headers: headers(t.operator.token) })).statusCode).toBe(401);
      expect((await app.inject({ ...hide, headers: headers(adminKey) })).statusCode).toBe(204);
      expect((await getOfferForTrader(t.ctx, t.ids[0]!, t.offer.id)).status).toBe("canceled");
      expect((await app.inject({ url: `/listings/${t.listings[1]}`, headers: headers(t.accounts[0]!.token) })).statusCode).toBe(404);
      expect((await app.inject({ ...hide, headers: headers(adminKey), payload: { hidden: false } })).statusCode).toBe(204);
      await runGlobal(t.ctx); t.offer = (await listOffersForTrader(t.ctx, t.ids[0]!, "open"))[0]!; await activate(t);
      expect((await app.inject({ method: "POST", url: `/admin/traders/${t.ids[0]}/suspend`, headers: headers(adminKey), payload: { suspended: true } })).statusCode).toBe(204);
      expect((await app.inject({ url: "/listings", headers: headers(t.accounts[0]!.token) })).statusCode).toBe(403);
      expect((await app.inject({ url: `/offers/${t.offer.id}`, headers: headers(t.accounts[0]!.token) })).statusCode).toBe(200);
      expect((await getOfferForTrader(t.ctx, t.ids[1]!, t.offer.id)).status).toBe("handover");
      const url = `/admin/offers/${t.offer.id}/delivery`;
      for (const token of [t.operator.token, t.accounts[1]!.token, adminKey]) expect((await app.inject({ url, headers: headers(token) })).statusCode).toBe(401);
      const operational = await app.inject({ url, headers: headers(t.ctx.config.operatorApiKey!) }); expect(operational.statusCode).toBe(200); expect(operational.json().consents[t.ids[0]!].phone).toBe("test-phone");
      expect((await app.inject({ method: "POST", url: `${url}/events`, headers: headers(t.ctx.config.operatorApiKey!), payload: { type: "fees_approved", eventId: randomUUID(), expectedVersion: operational.json().version, note: "Synthetic test evidence", payments: t.ids.map((traderId) => ({ traderId, basis: "waived", reference: "Synthetic", amount: 0, currency: "EUR" })) } })).statusCode).toBe(200);
      expect((await app.inject({ method: "DELETE", url: "/me", headers: headers(t.accounts[0]!.token) })).statusCode).toBe(204);
    } finally { await app.close(); }
  });
  it("deletes identity, PII, media, preferences and session while sanitizing terminal legacy history", async () => {
    const t = await setup(); const app = await buildApp(t.ctx); const owner = t.ids[0]!;
    const account = await linkVerifiedIdentity(t.ctx, owner, { issuer: "verified.example", subject: "private-subject" } as VerifiedAccountIdentity);
    await t.ctx.db.updateTable("trader_preferences").set({ courier_json: '{"phone":"private-phone"}' }).where("trader_id", "=", owner).execute();
    await t.ctx.db.updateTable("offers").set({ status: "completed", handover_method: "meetup", handover_json: '{"address":"private-address"}' }).where("id", "=", t.offer.id).execute();
    const path = `${t.listings[0]}/${newId()}.png`; await mkdir(dirname(join(t.ctx.config.uploadDir, path)), { recursive: true }); await writeFile(join(t.ctx.config.uploadDir, path), "private-photo");
    await t.ctx.db.updateTable("media").set({ path }).where("listing_id", "=", t.listings[0]!).execute();
    try {
      expect((await app.inject({ method: "DELETE", url: "/me", headers: headers(t.accounts[0]!.token) })).statusCode).toBe(204);
      expect((await app.inject({ url: "/me", headers: headers(t.accounts[0]!.token) })).statusCode).toBe(401);
      expect((await t.ctx.db.selectFrom("traders").select("display_name").where("id", "=", owner).executeTakeFirstOrThrow()).display_name).toBe("Deleted account");
      expect(await t.ctx.db.selectFrom("account_identities").selectAll().where("account_id", "=", account.accountId).execute()).toEqual([]);
      expect(await t.ctx.db.selectFrom("accounts").selectAll().where("trader_id", "=", owner).execute()).toEqual([]);
      expect(await t.ctx.db.selectFrom("trader_preferences").selectAll().where("trader_id", "=", owner).execute()).toEqual([]);
      expect(await t.ctx.db.selectFrom("media").selectAll().where("listing_id", "=", t.listings[0]!).execute()).toEqual([]); await expect(access(join(t.ctx.config.uploadDir, path))).rejects.toMatchObject({ code: "ENOENT" });
      const history = await app.inject({ url: `/offers/${t.offer.id}`, headers: headers(t.accounts[1]!.token) }); expect(history.statusCode).toBe(200);
      for (const text of ["Private trader 0", "Private item 0", "private-address"]) expect(history.body).not.toContain(text);
    } finally { await app.close(); }
  });
  it("persists moved-custody deletion, retains reservations and auto-finalizes only after physical returns", async () => {
    const t = await setup(); await activate(t); const app = await buildApp(t.ctx);
    await event(t, { type: "fees_approved", payments: t.ids.map((traderId) => ({ traderId, basis: "waived", reference: "Synthetic waiver", amount: 0, currency: "EUR" })) });
    await event(t, { type: "inbound_label", traderId: t.ids[0], carrier: "Test", trackingNumber: "TEST-IN", instructions: "Synthetic" });
    const unused = await publish(t.ctx, t.ids[0]!, "private old listing");
    try {
      expect((await app.inject({ method: "PUT", url: `/me/blocks/${t.ids[1]}`, headers: headers(t.accounts[0]!.token), payload: {} })).statusCode).toBe(204);
      const deleted = await app.inject({ method: "DELETE", url: "/me", headers: headers(t.accounts[0]!.token) }); expect(deleted.statusCode).toBe(202); const pending = deleted.json();
      expect(pending).toMatchObject({ status: "pending", offerIds: [t.offer.id], support: `/offers/${t.offer.id}/delivery/problem` }); expect((await app.inject({ url: pending.statusUrl })).json()).toEqual({ status: "pending" }); expect((await app.inject({ url: pending.statusUrl })).headers["cache-control"]).toBe("no-store");
      expect((await app.inject({ url: "/me", headers: headers(t.accounts[0]!.token) })).json().deletionStatus).toBe("pending"); expect((await app.inject({ url: "/listings", headers: headers(t.accounts[0]!.token) })).statusCode).toBe(403);
      expect((await t.ctx.db.selectFrom("listings").select("title").where("id", "=", unused).executeTakeFirstOrThrow()).title).toBe("Deleted item");
      await finalizePendingDeletions(t.ctx); expect((await getOfferForTrader(t.ctx, t.ids[0]!, t.offer.id)).status).toBe("handover");
      expect((await t.ctx.db.selectFrom("listings").select("status").where("id", "=", t.listings[0]!).executeTakeFirstOrThrow()).status).toBe("reserved");
      expect((await app.inject({ method: "POST", url: pending.support, headers: headers(t.accounts[0]!.token), payload: { message: "Please return my parcel for deletion" } })).statusCode).toBe(200);
      await event(t, { type: "received", traderId: t.ids[0] }); await event(t, { type: "return_label", traderId: t.ids[0], carrier: "Test", trackingNumber: "TEST-RETURN", instructions: "Synthetic" }); await event(t, { type: "returned", traderId: t.ids[0] });
      for (const traderId of t.ids.slice(1)) await event(t, { type: "not_sent", traderId });
      await finalizePendingDeletions(t.ctx); await finalizePendingDeletions(t.ctx);
      expect((await app.inject({ url: pending.statusUrl })).json()).toEqual({ status: "completed" }); expect((await app.inject({ url: "/me", headers: headers(t.accounts[0]!.token) })).statusCode).toBe(401);
      expect(await t.ctx.db.selectFrom("custody_deliveries").selectAll().where("offer_id", "=", t.offer.id).execute()).toEqual([]); expect(await t.ctx.db.selectFrom("custody_events").selectAll().where("offer_id", "=", t.offer.id).execute()).toEqual([]);
    } finally { await app.close(); }
  });
  it("cancels unshipped reservations atomically and leaves other traders' items published", async () => {
    const t = await setup(); await activate(t); const app = await buildApp(t.ctx);
    try {
      expect((await app.inject({ method: "DELETE", url: "/me", headers: headers(t.accounts[0]!.token) })).statusCode).toBe(204); expect((await getOfferForTrader(t.ctx, t.ids[1]!, t.offer.id)).status).toBe("canceled");
      expect((await t.ctx.db.selectFrom("listings").select("status").where("id", "in", t.listings.slice(1)).execute()).every((l) => l.status === "published")).toBe(true);
    } finally { await app.close(); }
  });
});
describe("trusted proxies and persistent AI caps", () => {
  it("bounds proxy trust and honors forwarded IP only from explicit trusted peers", async () => {
    for (const value of ["true", "1", "*", "0.0.0.0/0", "::/0", "127.0.0.1/33", "bogus", "127.0.0.1/32/extra"]) expect(() => loadConfig({ SWAP_TRUSTED_PROXIES: value })).toThrow(/SWAP_TRUSTED_PROXIES/);
    for (const trust of ["", "127.0.0.1/32"]) {
      const ctx = await makeCtx({ env: { RATE_LIMIT_AUTH_PER_MIN: "1", SWAP_TRUSTED_PROXIES: trust } }); contexts.push(ctx); const app = await buildApp(ctx);
      try {
        const create = (ip: string, remoteAddress = "127.0.0.1") => app.inject({ method: "POST", url: "/auth/device", remoteAddress, headers: { "x-forwarded-for": ip }, payload: {} });
        expect((await create("198.51.100.1")).statusCode).toBe(201); expect((await create("198.51.100.2")).statusCode).toBe(trust ? 201 : 429); expect((await create("198.51.100.1")).statusCode).toBe(429);
        if (trust) { expect((await create("198.51.100.3", "192.0.2.50")).statusCode).toBe(201); expect((await create("198.51.100.4", "192.0.2.50")).statusCode).toBe(429); }
      } finally { await app.close(); }
    }
  });
  it("persists settled/crash-held costs, coordinates connections and settles idempotently across UTC rollover", async () => {
    const ctx = await makeCtx(); contexts.push(ctx); let now = new Date("2026-01-01T23:59:59Z");
    const ledger = new SqliteDailyLedger(ctx.config.databaseUrl, () => now);
    const settled = ledger.reserve("one", 0.6, 1, 2); ledger.settle(settled, 0.4); ledger.settle(settled, 0.9); ledger.reserve("one", 0.5, 1, 2); ledger.close();
    const reopened = new SqliteDailyLedger(ctx.config.databaseUrl, () => now); const concurrent = new SqliteDailyLedger(ctx.config.databaseUrl, () => now);
    try {
      expect(reopened.spentBy("one")).toBe(0.4); expect(() => reopened.reserve("one", 0.11, 1, 2)).toThrow(/owner/);
      const held = reopened.reserve("two", 1, 2, 2); expect(() => concurrent.reserve("three", 0.11, 2, 2)).toThrow(/global/);
      now = new Date("2026-01-02T00:00:01Z"); reopened.settle(held, 0.7); expect(reopened.spentTotal()).toBe(0);
      const fresh = reopened.reserve("one", 1, 1, 2); reopened.release(fresh); reopened.release(fresh); expect(concurrent.reserve("one", 1, 1, 2).usd).toBe(1);
      expect((await ctx.db.selectFrom("ai_spend").selectAll().where("day", "=", "2026-01-01").execute()).find((r) => r.owner_id === "two")?.actual_usd).toBe(0.7);
    } finally { reopened.close(); concurrent.close(); }
  });
  it("wires the durable ledger into the default verifier provider and rejects shared service keys", async () => {
    const dir = tmpDir(); const config = loadConfig({ DATABASE_URL: `sqlite:${join(dir, "api.db")}`, VALUATION_PROVIDER: "verifier", ANTHROPIC_API_KEY: "offline-not-used", LOG_LEVEL: "silent" });
    const ctx = await createContext(config); contexts.push(ctx); expect(ctx.spendLedger).toBeInstanceOf(SqliteDailyLedger);
    const id = randomUUID(); expect(() => loadConfig({ SWAP_ADMIN_API_KEY: adminKey, SWAP_OPERATOR_API_KEY: adminKey, SWAP_OPERATOR_TRADER_ID: id, SWAP_ADMIN_TRADER_IDS: id })).toThrow(/different/);
  });
});
