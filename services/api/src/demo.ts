import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { InjectOptions } from "fastify";
import { createContext } from "./bootstrap";
import { loadConfig } from "./config";
import { buildApp } from "./http/app";
import { drainJobs } from "./jobs/valuation";
import { createTrader } from "./services/traders";
import type { DeliveryEvent } from "./services/delivery";

// This entry point runs only in a scratch DB with explicitly synthetic courier evidence.
// No carrier calls, real operator claims, addresses, payments or parcels are involved.
const pixel = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+s2ioAAAAASUVORK5CYII=", "base64");
const boundary = "swap-demo-media";
const upload = Buffer.concat([
  Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="synthetic.png"\r\nContent-Type: image/png\r\n\r\n`),
  pixel, Buffer.from(`\r\n--${boundary}--\r\n`),
]);

async function demo() {
  const dir = await mkdtemp(join(tmpdir(), "swap-courier-demo-"));
  try {
    const ctx = await createContext(loadConfig({ NODE_ENV: "development", SWAP_DEMO_COURIER: "true", DATABASE_URL: "sqlite::memory:", UPLOAD_DIR: dir, LOG_LEVEL: "silent", VALUATION_PROVIDER: "mock" }));
    const app = await buildApp(ctx);
    try {
      async function call<T = Record<string, unknown>>(token: string, { headers, ...request }: InjectOptions): Promise<T> {
        const response = await app.inject({ ...request, headers: { ...headers, authorization: `Bearer ${token}` } });
        assert.ok(response.statusCode < 300, `${request.method ?? "GET"} ${request.url}: ${response.body}`);
        return response.json<T>();
      }
      const operator = await createTrader(ctx, { displayName: "SYNTHETIC demo operator", isTest: true });
      ctx.config.adminTraderIds.push(operator.trader.id);
      ctx.config.operatorTraderId = operator.trader.id;
      ctx.config.operatorApiKey = "synthetic-demo-operator-key-not-for-production";
      const people = [];
      for (const name of ["Ana", "Boris", "Dara"]) {
        const account = await createTrader(ctx, { displayName: `SYNTHETIC ${name}`, isTest: true });
        people.push({ ...account, listingId: "" });
      }
      // Wants first: a real pre-listing account pick is saved before the final participant lists anything.
      for (const [i, p] of people.entries()) {
        const listing = await call<{ id: string }>(p.token, { method: "POST", url: "/listings", payload: { title: `Synthetic demo item ${i}`, purchasePrice: { amount: 80, currency: "EUR" } } });
        p.listingId = listing.id;
        await call(p.token, { method: "POST", url: `/listings/${listing.id}/media`, payload: upload, headers: { "content-type": `multipart/form-data; boundary=${boundary}` } });
        const published = await call<{ status: string; estimateStatus: string }>(p.token, { method: "POST", url: `/listings/${listing.id}/publish`, payload: {} });
        assert.equal(published.status, "published"); assert.equal(published.estimateStatus, "pending");
        if (i === 0) await call(people[2]!.token, { method: "PUT", url: "/me/wants", payload: { likes: [listing.id] } });
      }
      for (let i = 0; i < 2; i++) await call(people[i]!.token, { method: "PUT", url: "/me/wants", payload: { likes: [people[(i + 1) % 3]!.listingId] } });
      await drainJobs(ctx);
      const offers = await call<{ items: { id: string; size: number }[] }>(people[0]!.token, { url: "/me/offers?status=open" });
      assert.equal(offers.items.length, 1); assert.equal(offers.items[0]!.size, 3);
      const offerId = offers.items[0]!.id;
      for (const p of people) {
        await call(p.token, { method: "PUT", url: "/me/courier-profile", payload: { contactName: p.trader.display_name, phone: "synthetic-phone", pickupOffice: ctx.config.custodyPilot!.pickupOffices[0] } });
        await call(p.token, { method: "PUT", url: `/offers/${offerId}/delivery/consent`, payload: { termsVersion: ctx.config.custodyPilot!.version } });
        await call(p.token, { method: "POST", url: `/offers/${offerId}/accept` });
      }
      const operatorUrl = `/admin/offers/${offerId}/delivery`;
      async function event(body: Record<string, unknown>) {
        const snapshot = await call<{ version: number }>(ctx.config.operatorApiKey!, { url: operatorUrl });
        await call(ctx.config.operatorApiKey!, { method: "POST", url: `${operatorUrl}/events`, payload: { ...body, eventId: randomUUID(), expectedVersion: snapshot.version, note: "SYNTHETIC local demo evidence; no physical event occurred" } as DeliveryEvent });
      }
      await event({ type: "fees_approved", payments: people.map((p) => ({ traderId: p.trader.id, basis: "waived", reference: "SYNTHETIC demo waiver", amount: 0, currency: "EUR" })) });
      for (const p of people) {
        await event({ type: "inbound_label", traderId: p.trader.id, carrier: "synthetic-demo", trackingNumber: `DEMO-IN-${p.trader.id}`, instructions: "SIMULATION ONLY; do not send parcels" });
        await event({ type: "received", traderId: p.trader.id });
        await event({ type: "passed", traderId: p.trader.id });
      }
      await event({ type: "release" });
      for (const p of people) {
        await event({ type: "outbound", traderId: p.trader.id, carrier: "synthetic-demo", trackingNumber: `DEMO-OUT-${p.trader.id}`, instructions: "SYNTHETIC dispatch" });
        await event({ type: "delivered", traderId: p.trader.id });
      }
      for (const p of people) await call(p.token, { method: "POST", url: `/offers/${offerId}/delivery/acknowledge` });
      const completed = await call<{ status: string; delivery: { phase: string } }>(people[0]!.token, { url: `/offers/${offerId}` });
      assert.equal(completed.status, "completed"); assert.equal(completed.delivery.phase, "completed");
      assert.equal((await ctx.db.selectFrom("listings").select("id").where("status", "=", "swapped").execute()).length, 3);
      await drainJobs(ctx); // Estimates may finish after the swap; a stale job cannot alter custody state.
      console.log("SYNTHETIC demo: pre-listing picks → photo publication → one 3-person courier offer → saved details/consent → waived fee ledger → intake → inspection → release → dispatch → delivery → acknowledgements → completed. No real parcels, payments or carrier calls.");
    } finally { await app.close(); await ctx.db.destroy(); }
  } finally { await rm(dir, { recursive: true, force: true }); }
}
await demo();
