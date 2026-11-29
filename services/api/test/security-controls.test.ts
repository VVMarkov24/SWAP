import { randomBytes, randomUUID } from "node:crypto";
import { afterEach, describe, expect, it } from "vitest";
import Fastify from "fastify";
import { configuredRateLimits } from "../src/http/rate-limit";
import type { AppContext } from "../src/context";
import { buildApp } from "../src/http/app";
import { acceptOffer } from "../src/services/offers";
import { deliveryEvent, operatorDelivery, type DeliveryEvent } from "../src/services/delivery";
import { makeCtx, trader } from "./helpers/fixtures";
import { sharedCustody } from "./helpers/custody";

const contexts: AppContext[] = [];
afterEach(async () => { for (const ctx of contexts.splice(0)) await ctx.db.destroy(); });
const headers = (token: string) => ({ authorization: `Bearer ${token}` });
async function context(env: Record<string, string> = {}) {
  const ctx = await makeCtx({ env }); contexts.push(ctx);
  ctx.config.adminApiKey = randomBytes(32).toString("base64url");
  ctx.config.operatorApiKey = randomBytes(32).toString("base64url");
  const operator = await trader(ctx, "Test operator");
  ctx.config.operatorTraderId = operator.trader.id;
  ctx.config.adminTraderIds.push(operator.trader.id);
  return { ctx, operator };
}

describe("C7 defensive service controls", () => {
  it("compares provisioned service credentials without changing token or role compatibility", async () => {
    const { ctx, operator } = await context(); const app = await buildApp(ctx);
    try {
      const list = (token: string) => app.inject({ url: "/admin/reports", headers: headers(token) });
      expect((await list(ctx.config.adminApiKey!)).statusCode).toBe(200);
      for (const token of [ctx.config.operatorApiKey!, operator.token, randomBytes(32).toString("base64url"), "unconfigured"])
        expect((await list(token)).statusCode).toBe(401);
      expect((await app.inject({ url: `/admin/offers/${randomUUID()}/delivery`, headers: headers(ctx.config.operatorApiKey!) })).statusCode).toBe(404);
      expect((await app.inject({ url: "/me", headers: headers(operator.token) })).statusCode).toBe(200);
    } finally { await app.close(); }
  });

  it("limits failed auth before verification with separate admin, operator, signup and receipt scopes", async () => {
    const { ctx } = await context({ RATE_LIMIT_SERVICE_AUTH_PER_MIN: "1", RATE_LIMIT_DELETION_RECEIPTS_PER_MIN: "1" });
    let now = new Date("2026-01-01T12:00:00Z"); ctx.clock = () => now;
    const app = await buildApp(ctx);
    try {
      const denied = await app.inject({ url: "/admin/reports" }); expect(denied.statusCode).toBe(401);
      const limited = await app.inject({ url: "/admin/reports", headers: headers(ctx.config.adminApiKey!) });
      expect(limited.statusCode).toBe(429); expect(Number(limited.headers["retry-after"])).toBeGreaterThan(0);
      expect((await app.inject({ url: `/admin/offers/${randomUUID()}/delivery`, headers: headers(ctx.config.operatorApiKey!) })).statusCode).toBe(404);
      expect((await app.inject({ method: "POST", url: "/auth/device", payload: {} })).statusCode).toBe(201);
      const receipt = () => app.inject({ url: `/account-deletions/${randomBytes(32).toString("hex")}` });
      expect((await receipt()).statusCode).toBe(404); expect((await receipt()).statusCode).toBe(429);
      now = new Date(now.getTime() + 60_000);
      expect((await app.inject({ url: "/admin/reports", headers: headers(ctx.config.adminApiKey!) })).statusCode).toBe(200);
      expect((await receipt()).statusCode).toBe(404);
    } finally { await app.close(); }
  });

  it("limits media before lookup with independent trader and operator scopes", async () => {
    const { ctx, operator } = await context({ RATE_LIMIT_MEDIA_PER_MIN: "1" });
    const second = await trader(ctx, "Second media viewer"); const app = await buildApp(ctx);
    try {
      const media = `/media/${randomUUID()}`;
      expect((await app.inject({ url: media, headers: headers(operator.token) })).statusCode).toBe(404);
      expect((await app.inject({ url: media, headers: headers(operator.token) })).statusCode).toBe(429);
      expect((await app.inject({ url: media, headers: headers(second.token) })).statusCode).toBe(404);
      const custodyMedia = `/admin/media/${randomUUID()}`;
      expect((await app.inject({ url: custodyMedia, headers: headers(ctx.config.operatorApiKey!) })).statusCode).toBe(404);
      expect((await app.inject({ url: custodyMedia, headers: headers(ctx.config.operatorApiKey!) })).statusCode).toBe(429);
      expect((await app.inject({ url: `/admin/offers/${randomUUID()}/delivery`, headers: headers(ctx.config.operatorApiKey!) })).statusCode).toBe(404);
    } finally { await app.close(); }
  });

  it("limits repeated pending deletion requests without spending the public receipt-polling window", async () => {
    const ctx = await makeCtx({ env: { RATE_LIMIT_ACCOUNT_DELETIONS_PER_MIN: "1" } }); contexts.push(ctx);
    const s = await sharedCustody(ctx);
    // An unarranged historical handover has no proof that shipment never began.
    await ctx.db.updateTable("offers").set({ status: "handover" }).where("id", "=", s.withB).execute();
    const app = await buildApp(ctx);
    try {
      const deletion = { method: "DELETE" as const, url: "/me", headers: headers(s.accounts[0]!.token) };
      const pending = await app.inject(deletion); expect(pending.statusCode).toBe(202);
      expect((await app.inject(deletion)).statusCode).toBe(429);
      expect((await app.inject({ url: pending.json().statusUrl })).json()).toEqual({ status: "pending" });
    } finally { await app.close(); }
  });

  it("updates only a persisted participant's own parcel and preserves the serialized state and issue transition", async () => {
    const ctx = await makeCtx(); contexts.push(ctx); const s = await sharedCustody(ctx);
    const participants = [s.A, s.D, s.B];
    for (const id of participants) await acceptOffer(ctx, id, s.withB);
    const operator = s.operator.trader.id;
    const view = () => operatorDelivery(ctx, operator, s.withB);
    const event = async (body: Record<string, unknown>) => {
      const snapshot = await view();
      return deliveryEvent(ctx, operator, s.withB, { ...body, note: "Synthetic defensive regression", eventId: randomUUID(), expectedVersion: snapshot.version } as DeliveryEvent);
    };
    await event({ type: "fees_approved", payments: participants.map((traderId) => ({ traderId, basis: "waived", reference: "Synthetic waiver", amount: 0, currency: "EUR" })) });
    const before = await view();
    await expect(event({ type: "received", traderId: s.C })).rejects.toMatchObject({ status: 404 });
    expect((await view()).version).toBe(before.version);
    await event({ type: "inbound_label", traderId: s.A, carrier: "test", trackingNumber: "TEST-IN", instructions: "Synthetic only" });
    await event({ type: "received", traderId: s.A });
    await event({ type: "issue", traderId: s.A });
    const after = await view();
    expect(after.parcels[s.A]?.status).toBe("return_pending");
    expect(after.parcels[s.B]?.status).toBe("awaiting_label");
    expect(Object.keys(after.parcels).sort()).toEqual([...participants].sort());
    expect(Object.hasOwn(after.parcels, s.A)).toBe(true);
    const stored = await ctx.db.selectFrom("custody_deliveries").select("state_json").where("offer_id", "=", s.withB).executeTakeFirstOrThrow();
    expect(JSON.parse(stored.state_json).parcels).toEqual(after.parcels);
  });
});


describe("executable Fastify rate-limit policies", () => {
  it("reads route max/scope/caller settings and shares aligned custom-clock windows across routes", async () => {
    const app = Fastify({ logger: false });
    let now = new Date("2026-01-01T12:00:59.500Z");
    const enforce = configuredRateLimits(() => now);
    const shared = {
      config: { rateLimit: [{ scope: "shared", max: 2, key: "ip" as const }] },
      onRequest: async (req: import("fastify").FastifyRequest) => enforce(req),
    };
    app.get("/first", shared, async () => ({ ok: true }));
    app.get("/second", shared, async () => ({ ok: true }));
    app.get("/separate", {
      config: { rateLimit: [{ scope: "separate", max: 1, key: "ip" }] },
      onRequest: async (req) => enforce(req),
    }, async () => ({ ok: true }));
    try {
      expect((await app.inject({ url: "/first" })).statusCode).toBe(200);
      expect((await app.inject({ url: "/second" })).statusCode).toBe(200);
      expect((await app.inject({ url: "/first" })).statusCode).toBe(429);
      expect((await app.inject({ url: "/separate" })).statusCode).toBe(200);
      expect((await app.inject({ url: "/separate" })).statusCode).toBe(429);
      expect((await app.inject({ url: "/first", remoteAddress: "192.0.2.2" })).statusCode).toBe(200);
      now = new Date("2026-01-01T12:01:00.000Z");
      expect((await app.inject({ url: "/first" })).statusCode).toBe(200);
      expect((await app.inject({ url: "/separate" })).statusCode).toBe(200);
    } finally { await app.close(); }
  });

  it("fails closed before the handler when a required service policy is absent", async () => {
    const app = Fastify({ logger: false }); const enforce = configuredRateLimits(() => new Date());
    let handled = 0;
    app.get("/missing-policy", { onRequest: async (req) => enforce(req, "required") }, async () => { handled++; });
    app.get("/missing-scope", {
      config: { rateLimit: [{ scope: "other", max: 5, key: "ip" }] },
      onRequest: async (req) => enforce(req, "required"),
    }, async () => { handled++; });
    try {
      expect((await app.inject({ url: "/missing-policy" })).statusCode).toBe(500);
      expect((await app.inject({ url: "/missing-scope" })).statusCode).toBe(500);
      expect(handled).toBe(0);
    } finally { await app.close(); }
  });

  it("rejects incompatible scope definitions rather than silently accepting a weaker route cap", async () => {
    const app = Fastify({ logger: false }); const enforce = configuredRateLimits(() => new Date());
    for (const max of [1, 2]) app.get(`/max-${max}`, {
      config: { rateLimit: [{ scope: "shared", max, key: "ip" }] },
      onRequest: async (req) => enforce(req),
    }, async () => ({ ok: true }));
    try {
      expect((await app.inject({ url: "/max-1" })).statusCode).toBe(200);
      expect((await app.inject({ url: "/max-2" })).statusCode).toBe(500);
    } finally { await app.close(); }
  });
});
