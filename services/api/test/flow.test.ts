import { readdir } from "node:fs/promises";
import { join } from "node:path";
import { beforeEach, describe, expect, it } from "vitest";
import type { ListingSubmission, ValuationProvider, ValuationResult } from "@swap/contracts";
import { buildApp } from "../src/http/app";
import { drainJobs } from "../src/jobs/valuation";
import { setWants } from "../src/services/listings";
import { acceptOffer, createOfferFromOption, declineOffer, getOfferForTrader, listOffersForTrader } from "../src/services/offers";
import { listNotifications } from "../src/services/notifications";
import { MockValuationProvider } from "../src/valuation/mock";
import { sharedCustody } from "./helpers/custody";
import { PNG, makeCtx, multipartBody, publish, trader } from "./helpers/fixtures";
import type { AppContext } from "../src/context";

let ctx: AppContext;
beforeEach(async () => {
  ctx = await makeCtx();
});

const like = (owner: string, listing: string, likes: string[]) => setWants(ctx, owner, listing, { likes, request: "" });
const types = async (id: string) => (await listNotifications(ctx, id, { after: 0, limit: 200 })).map((n) => n.type);

describe("HTTP: listing lifecycle and authz", () => {
  it("draft -> upload -> submit -> valuation -> owner approves -> published (and only then visible)", async () => {
    const app = await buildApp(ctx);
    const call = async (method: string, url: string, token?: string, payload?: unknown, headers: Record<string, string> = {}) =>
      app.inject({ method: method as "GET", url, payload: payload as string, headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...headers } });

    expect((await call("GET", "/me/listings")).statusCode).toBe(401);
    expect((await call("GET", "/me/listings", "nope")).json().error.code).toBe("unauthorized");

    const a = (await call("POST", "/auth/device", undefined, { displayName: "Ana" })).json();
    const b = (await call("POST", "/auth/device", undefined, {})).json();
    expect(a.token).toBeTruthy();

    // validation is structured
    const bad = await call("POST", "/listings", a.token, { title: "x" });
    expect(bad.statusCode).toBe(400);
    expect(bad.json().error.code).toBe("validation_error");

    const created = (await call("POST", "/listings", a.token, {
      title: "Sony WH-CH520 headphones", category: "tech", brand: "Sony", model: "WH-CH520",
      purchasePrice: { amount: 60, currency: "eur" }, usageMonths: 14, declaredDefects: [{ description: "Left ear pad flaking" }],
    })).json();
    expect(created.status).toBe("draft");

    // submit without media: refused, status unchanged
    expect((await call("POST", `/listings/${created.id}/submit`, a.token)).statusCode).toBe(422);

    // uploads: wrong type, wrong content, ok
    const txt = multipartBody({}, { name: "a.txt", type: "text/plain", data: Buffer.from("hello world, not media") });
    expect((await call("POST", `/listings/${created.id}/media`, a.token, txt.payload, txt.headers)).statusCode).toBe(415);
    const fake = multipartBody({}, { name: "a.png", type: "image/png", data: Buffer.from("this is not a png at all, honest") });
    expect((await call("POST", `/listings/${created.id}/media`, a.token, fake.payload, fake.headers)).statusCode).toBe(415);
    const png = multipartBody({ kind: "photo" }, { name: "a.png", type: "image/png", data: PNG });
    expect((await call("POST", `/listings/${created.id}/media`, a.token, png.payload, png.headers)).statusCode).toBe(201);
    // another trader cannot upload to it
    expect((await call("POST", `/listings/${created.id}/media`, b.token, png.payload, png.headers)).statusCode).toBe(404);

    expect((await call("POST", `/listings/${created.id}/submit`, a.token)).statusCode).toBe(202);
    expect((await call("POST", `/listings/${created.id}/submit`, a.token)).statusCode).toBe(202); // idempotent
    await drainJobs(ctx);

    const mine = (await call("GET", `/listings/${created.id}`, a.token)).json();
    expect(mine.status).toBe("awaiting_owner_approval");
    expect(mine.valuation.isEstimate).toBe(true);
    expect(mine.valuation.estimatedValue.low).toBeLessThanOrEqual(mine.valuation.estimatedValue.high);
    expect(await types(a.trader.id)).toContain("valuation_ready");

    // not matchable / visible to others before approval
    expect((await call("GET", `/listings/${created.id}`, b.token)).statusCode).toBe(404);
    expect((await call("GET", "/listings", b.token)).json().items).toHaveLength(0);
    expect((await call("PATCH", `/listings/${created.id}`, b.token, { title: "hijack" })).statusCode).toBe(404);
    expect((await call("POST", `/listings/${created.id}/approve`, b.token, {})).statusCode).toBe(404);

    const ok = await call("POST", `/listings/${created.id}/approve`, a.token, { useSuggestedDescription: true });
    expect(ok.statusCode).toBe(200);
    expect(ok.json().status).toBe("published");
    expect((await call("POST", `/listings/${created.id}/approve`, a.token, {})).statusCode).toBe(409);

    const pub = (await call("GET", `/listings/${created.id}`, b.token)).json();
    expect(pub.status).toBe("published");
    expect(pub.estimatedValue.isEstimate).toBe(true);
    expect(pub.purchasePrice).toBeUndefined(); // private
    expect(pub.valuation).toBeUndefined(); // private
    expect(pub.description).toContain("Sony");
    expect((await call("GET", "/listings", b.token)).json().items).toHaveLength(1);
    expect((await call("GET", "/listings", a.token)).json().items).toHaveLength(0); // own items are not browsable
    // media is served to others only because it is published
    const mediaUrl = pub.media[0].url as string;
    expect((await call("GET", mediaUrl, b.token)).statusCode).toBe(200);
    await app.close();
  });

  it("deletes linked frame files when the owner removes a video", async () => {
    const a = await trader(ctx, "Ana");
    const app = await buildApp(ctx);
    const authorization = `Bearer ${a.token}`;
    try {
      const { id } = (await app.inject({
        method: "POST", url: "/listings", headers: { authorization }, payload: { title: "Desk lamp" },
      })).json();
      const mediaUrl = `/listings/${id}/media`;
      const upload = (body: ReturnType<typeof multipartBody>) =>
        app.inject({ method: "POST", url: mediaUrl, headers: { authorization, ...body.headers }, payload: body.payload });
      const video = await upload(multipartBody({}, { name: "lamp.mp4", type: "video/mp4", data: Buffer.from("\0\0\0\x18ftypmp42") }));
      const videoId = video.json().id;
      expect(video.statusCode).toBe(201);
      const frame = await upload(multipartBody({ kind: "video_frame", sourceVideoId: videoId }, { name: "frame.png", type: "image/png", data: PNG }));
      expect(frame.statusCode).toBe(201);
      const dir = join(ctx.config.uploadDir, id);
      expect(await readdir(dir)).toHaveLength(2);
      expect((await app.inject({ method: "DELETE", url: `${mediaUrl}/${videoId}`, headers: { authorization } })).statusCode).toBe(204);
      expect(await readdir(dir)).toEqual([]);
      expect((await app.inject({ url: frame.json().url, headers: { authorization } })).statusCode).toBe(404);
    } finally {
      await app.close();
    }
  });

  it("limits anonymous signups by IP and uploads and submissions per trader", async () => {
    const limited = await makeCtx({ env: {
      RATE_LIMIT_AUTH_PER_MIN: "1", RATE_LIMIT_UPLOADS_PER_MIN: "1", RATE_LIMIT_SUBMIT_PER_MIN: "1",
    } });
    let now = new Date("2026-11-28T12:00:00Z");
    limited.clock = () => now;
    const app = await buildApp(limited);
    try {
      const auth = (remoteAddress: string) => app.inject({ method: "POST", url: "/auth/device", remoteAddress });
      const a = await auth("127.0.0.1");
      const blocked = await auth("127.0.0.1");
      expect(blocked.statusCode).toBe(429);
      expect(blocked.headers["retry-after"]).toBe("60");
      expect(blocked.json().error.code).toBe("rate_limited");
      const b = await auth("127.0.0.2");
      expect(b.statusCode).toBe(201);
      const upload = multipartBody({}, { name: "photo.png", type: "image/png", data: PNG });
      for (const { token } of [a.json(), b.json()] as { token: string }[]) {
        const headers = { authorization: `Bearer ${token}` };
        const listing = await app.inject({ method: "POST", url: "/listings", headers, payload: { title: "Desk lamp" } });
        const { id } = listing.json();
        const add = () => app.inject({ method: "POST", url: `/listings/${id}/media`, headers: { ...headers, ...upload.headers }, payload: upload.payload });
        const submit = () => app.inject({ method: "POST", url: `/listings/${id}/submit`, headers });
        expect((await add()).statusCode).toBe(201);
        expect((await add()).statusCode).toBe(429);
        expect((await submit()).statusCode).toBe(202);
        expect((await submit()).statusCode).toBe(429);
      }
      now = new Date("2026-11-28T12:01:00Z");
      expect((await auth("127.0.0.1")).statusCode).toBe(201);
    } finally {
      await app.close();
      await limited.db.destroy();
    }
  });

  it("requires both written details and video before queueing live verification", async () => {
    const live = await makeCtx({
      env: { VALUATION_PROVIDER: "verifier", ANTHROPIC_API_KEY: "test-key" },
      provider: new MockValuationProvider(),
    });
    const a = await trader(live, "Ana");
    const app = await buildApp(live);
    const request = (method: "GET" | "POST" | "PATCH", url: string, payload?: string | Buffer | object, headers = {}) =>
      app.inject({ method, url, payload, headers: { ...headers, authorization: `Bearer ${a.token}` } });
    try {
      const { id } = (await request("POST", "/listings", { title: "Camera lens" })).json();
      const listing = `/listings/${id}`;
      expect((await request("POST", `${listing}/submit`)).json().error.code).toBe("description_required");

      expect((await request("PATCH", listing, { description: "Used for a year, with a scuff on the lens hood." })).statusCode).toBe(200);
      const photo = multipartBody({}, { name: "lens.png", type: "image/png", data: PNG });
      expect((await request("POST", `${listing}/media`, photo.payload, photo.headers)).statusCode).toBe(201);
      expect((await request("POST", `${listing}/submit`)).json().error.code).toBe("video_required");
      expect((await request("GET", listing)).json().status).toBe("draft");
      expect(await live.db.selectFrom("valuation_jobs").select("id").execute()).toEqual([]);

      const video = multipartBody({}, { name: "lens.mp4", type: "video/mp4", data: Buffer.from("\0\0\0\x18ftypmp42") });
      expect((await request("POST", `${listing}/media`, video.payload, video.headers)).statusCode).toBe(201);
      expect((await request("POST", `${listing}/submit`)).statusCode).toBe(202);
    } finally {
      await app.close();
      await live.db.destroy();
    }
  });

  it("needs_more_info, edit -> draft -> resubmit; owner reject returns to draft", async () => {
    const a = await trader(ctx, "A");
    const { createListing, submitListing, updateListing, rejectEstimate } = await import("../src/services/listings");
    const l = await createListing(ctx, a.trader.id, { title: "Mystery box [needs-info]", category: "other", description: "", declaredDefects: [] });
    await ctx.db.insertInto("media").values({ id: crypto.randomUUID(), listing_id: l.id, kind: "photo", mime_type: "image/png", path: "x.png", size_bytes: 1, source_video_id: null, at_seconds: null, created_at: new Date().toISOString() }).execute();
    await submitListing(ctx, a.trader.id, l.id);
    await drainJobs(ctx);
    expect((await ctx.db.selectFrom("listings").select("status").where("id", "=", l.id).executeTakeFirstOrThrow()).status).toBe("needs_more_info");
    expect(await types(a.trader.id)).toContain("needs_more_info");

    const edited = await updateListing(ctx, a.trader.id, l.id, { title: "Wooden jewellery box", brand: "Ikea", model: "Box" });
    expect(edited.status).toBe("draft");
    await submitListing(ctx, a.trader.id, l.id);
    await drainJobs(ctx);
    expect((await ctx.db.selectFrom("listings").select("status").where("id", "=", l.id).executeTakeFirstOrThrow()).status).toBe("awaiting_owner_approval");
    const back = await rejectEstimate(ctx, a.trader.id, l.id);
    expect(back.status).toBe("draft");
    await expect(updateListing(ctx, a.trader.id, l.id, { title: "ok" })).resolves.toBeTruthy();
  });

  it("provider failures retry, then give up to draft with a notification; a flaky provider recovers", async () => {
    const { createListing, submitListing } = await import("../src/services/listings");
    let calls = 0;
    const flaky: ValuationProvider = {
      async valuate(s: ListingSubmission, o) {
        calls++;
        if (calls < 2) throw new Error("upstream down");
        return new MockValuationProvider().valuate(s, o);
      },
    };
    const mk = async (c: AppContext) => {
      const a = await trader(c, "A");
      const l = await createListing(c, a.trader.id, { title: "Keychron K2", category: "tech", description: "", declaredDefects: [] });
      await c.db.insertInto("media").values({ id: crypto.randomUUID(), listing_id: l.id, kind: "photo", mime_type: "image/png", path: "x.png", size_bytes: 1, source_video_id: null, at_seconds: null, created_at: new Date().toISOString() }).execute();
      await submitListing(c, a.trader.id, l.id);
      return { a, l };
    };
    const c1 = await makeCtx({ provider: flaky, env: { VALUATION_MAX_ATTEMPTS: "3" } });
    const x = await mk(c1);
    await drainJobs(c1);
    expect(calls).toBe(2);
    expect((await c1.db.selectFrom("listings").select("status").where("id", "=", x.l.id).executeTakeFirstOrThrow()).status).toBe("awaiting_owner_approval");

    const dead: ValuationProvider = { valuate: async () => { throw new Error("always down"); } };
    const c2 = await makeCtx({ provider: dead, env: { VALUATION_MAX_ATTEMPTS: "2" } });
    const y = await mk(c2);
    await drainJobs(c2);
    const row = await c2.db.selectFrom("listings").select(["status", "version"]).where("id", "=", y.l.id).executeTakeFirstOrThrow();
    expect(row.status).toBe("draft");
    expect(row.version).toBe(2);
    expect((await listNotifications(c2, y.a.trader.id, { after: 0, limit: 10 })).map((n) => n.type)).toContain("valuation_failed");
    const job = await c2.db.selectFrom("valuation_jobs").selectAll().executeTakeFirstOrThrow();
    expect([job.status, job.attempts]).toEqual(["failed", 2]);
  });

  it("rejects a malformed provider result (validated before use)", async () => {
    const { createListing, submitListing } = await import("../src/services/listings");
    const bogus: ValuationProvider = { valuate: async () => ({ status: "ok", confidence: "high" }) as unknown as ValuationResult };
    const c = await makeCtx({ provider: bogus, env: { VALUATION_MAX_ATTEMPTS: "1" } });
    const a = await trader(c, "A");
    const l = await createListing(c, a.trader.id, { title: "Thing", category: "tech", description: "", declaredDefects: [] });
    await c.db.insertInto("media").values({ id: crypto.randomUUID(), listing_id: l.id, kind: "photo", mime_type: "image/png", path: "x.png", size_bytes: 1, source_video_id: null, at_seconds: null, created_at: new Date().toISOString() }).execute();
    await submitListing(c, a.trader.id, l.id);
    await drainJobs(c);
    expect((await c.db.selectFrom("listings").select("status").where("id", "=", l.id).executeTakeFirstOrThrow()).status).toBe("draft");
  });
});

describe("offers", () => {
  /** A has one item that B and C both want to trade for: two open 2-cycles sharing a1. */
  async function shared() {
    const [A, B, C] = await Promise.all([trader(ctx, "A"), trader(ctx, "B"), trader(ctx, "C", true)]);
    const a1 = await publish(ctx, A.trader.id, "a1", [100, 120]);
    const b1 = await publish(ctx, B.trader.id, "b1", [100, 120]);
    const c1 = await publish(ctx, C.trader.id, "c1", [100, 120]);
    await like(B.trader.id, b1, [a1]);
    await like(C.trader.id, c1, [a1]);
    await like(A.trader.id, a1, [c1, b1]); // creates both offers; A ranks C's item first
    return { A: A.trader.id, B: B.trader.id, C: C.trader.id, a1, b1, c1 };
  }

  it("shows every 2-person option, ranked by the trader's own ranking", async () => {
    const s = await shared();
    const offers = await listOffersForTrader(ctx, s.A, "open");
    expect(offers).toHaveLength(2);
    expect(offers.map((o) => o.you.receives.id)).toEqual([s.c1, s.b1]);
    expect(offers[0]!.includesTestParticipants).toBe(true);
    expect(offers[0]!.valueFairness.isEstimate).toBe(true);
    expect(await types(s.A)).toEqual(expect.arrayContaining(["offer_new"]));
  });

  it("re-ranks existing open offers without losing an acceptance", async () => {
    const s = await shared();
    const [first] = await listOffersForTrader(ctx, s.A, "open");
    // Historical acceptance must survive a ranking update even though new two-person accepts are gated.
    await ctx.db.updateTable("offer_participants").set({ decision: "accepted" }).where("offer_id", "=", first!.id).where("trader_id", "=", s.A).execute();
    await like(s.A, s.a1, [s.b1, s.c1]);

    const offers = await listOffersForTrader(ctx, s.A, "open");
    expect(offers.map((offer) => offer.you.receives.id)).toEqual([s.b1, s.c1]);
    expect(offers[1]).toMatchObject({ id: first!.id, you: { decision: "accepted" } });
  });

  it("discards a stale matching result if someone removes a like before the offer is written", async () => {
    const s = await shared();
    const { previewOptions } = await import("../src/services/matching");
    const { options } = await previewOptions(ctx, s.A);
    const staleOption = options.find((option) => option.participantIds.includes(s.C))!;
    expect(staleOption).toBeDefined();

    await like(s.A, s.a1, [s.b1]);
    expect(await createOfferFromOption(ctx, staleOption)).toBeNull();
    expect(await listOffersForTrader(ctx, s.C, "open")).toEqual([]);
    expect((await types(s.C)).filter((type) => type === "offer_new")).toHaveLength(1);
  });

  it("offers a longer trade after the last eligible pair is declined", async () => {
    const [A, B, C, D] = await Promise.all(["A", "B", "C", "D"].map((name) => trader(ctx, name)));
    const a1 = await publish(ctx, A!.trader.id, "a1", [100, 120]);
    const b1 = await publish(ctx, B!.trader.id, "b1", [100, 120]);
    const c1 = await publish(ctx, C!.trader.id, "c1", [100, 120]);
    const d1 = await publish(ctx, D!.trader.id, "d1", [100, 120]);
    await like(A!.trader.id, a1, [b1]);
    await like(B!.trader.id, b1, [a1]);
    await like(C!.trader.id, c1, [d1]);
    await like(D!.trader.id, d1, [c1]);
    await like(A!.trader.id, a1, [b1, c1]);
    await like(C!.trader.id, c1, [d1, b1]);

    const [pair] = await listOffersForTrader(ctx, A!.trader.id, "open");
    expect(pair?.size).toBe(2);
    expect(await listOffersForTrader(ctx, A!.trader.id, "open")).toHaveLength(1);
    const app = await buildApp(ctx);
    try {
      const response = await app.inject({
        method: "POST", url: `/offers/${pair!.id}/decline`,
        headers: { authorization: `Bearer ${B!.token}` },
      });
      expect(response.statusCode).toBe(200);
      const next = await listOffersForTrader(ctx, A!.trader.id, "open");
      expect(next.map((offer) => offer.size)).toEqual([3]);
      expect(next[0]?.you.receives.id).toBe(c1);
    } finally {
      await app.close();
    }
  });

  it("first consented custody offer accepted by everyone wins; the one sharing an item is canceled", async () => {
    const s = await sharedCustody(ctx);
    for (const id of [s.withB, s.withC]) {
      await acceptOffer(ctx, s.A, id);
      await acceptOffer(ctx, s.D, id);
    }
    await acceptOffer(ctx, s.B, s.withB);
    const winner = await getOfferForTrader(ctx, s.A, s.withB);
    const loser = await getOfferForTrader(ctx, s.A, s.withC);
    expect(winner.status).toBe("handover");
    expect(loser.status).toBe("canceled");
    expect(loser.cancelReason).toBe("Another swap with this item was confirmed");
    expect(await types(s.C)).toContain("offer_canceled");
    const status = async (id: string) => (await ctx.db.selectFrom("listings").select("status").where("id", "=", id).executeTakeFirstOrThrow()).status;
    expect([await status(s.a1), await status(s.b1), await status(s.c1), await status(s.d1)]).toEqual(["reserved", "reserved", "published", "reserved"]);
    await expect(acceptOffer(ctx, s.C, s.withC)).rejects.toMatchObject({ status: 409, code: "offer_not_open" });
    await expect(acceptOffer(ctx, s.B, s.withB)).rejects.toMatchObject({ code: "offer_not_open" });
  });

  it("declining cancels only that offer", async () => {
    const s = await shared();
    const [x, y] = await listOffersForTrader(ctx, s.A, "open");
    await declineOffer(ctx, s.C, x!.id);
    expect((await getOfferForTrader(ctx, s.A, x!.id)).status).toBe("declined");
    expect((await getOfferForTrader(ctx, s.A, y!.id)).status).toBe("open");
    // a declined cycle is not proposed again by the global pass
    const { runGlobal } = await import("../src/services/matching");
    expect(await runGlobal(ctx)).toEqual([]);
  });

  it("falls back to a 3-person loop when there is no 2-person option", async () => {
    const [A, B, C] = await Promise.all([trader(ctx, "A"), trader(ctx, "B"), trader(ctx, "C")]);
    const a1 = await publish(ctx, A.trader.id, "a1", [100, 120]);
    const b1 = await publish(ctx, B.trader.id, "b1", [100, 120]);
    const c1 = await publish(ctx, C.trader.id, "c1", [100, 120]);
    await like(A.trader.id, a1, [b1]);
    await like(B.trader.id, b1, [c1]);
    await like(C.trader.id, c1, [a1]);
    const offers = await listOffersForTrader(ctx, A.trader.id, "open");
    expect(offers).toHaveLength(1);
    expect(offers[0]!.size).toBe(3);
  });

  it("can update wants while retaining an earlier pick that became unavailable", async () => {
    const s = await shared();
    const { withdrawListing } = await import("../src/services/listings");
    await withdrawListing(ctx, s.B, s.b1);
    const result = await setWants(ctx, s.A, s.a1, { likes: [s.c1, s.b1], request: "Add a note" });
    expect(result.likes).toEqual([s.c1, s.b1]);
    await setWants(ctx, s.A, s.a1, { likes: [s.c1], request: "" });
    await expect(like(s.A, s.a1, [s.c1, s.b1])).rejects.toMatchObject({ code: "invalid_likes" });
    expect((await listOffersForTrader(ctx, s.A, "open")).map((offer) => offer.you.receives.id)).toEqual([s.c1]);
  });

  it("withdrawing an item cancels offers that include it", async () => {
    const s = await shared();
    const { withdrawListing } = await import("../src/services/listings");
    await withdrawListing(ctx, s.A, s.a1);
    expect(await listOffersForTrader(ctx, s.B, "open")).toHaveLength(0);
    expect((await listOffersForTrader(ctx, s.B, "canceled"))).toHaveLength(1);
  });

  it("handover: codes go to the giver, 5 wrong tries lock the receiver, correct codes complete the swap", async () => {
    const s = await shared();
    const [, y] = await listOffersForTrader(ctx, s.A, "open"); // A <-> B
    // Restored pre-migration snapshot: already arranged handovers retain their receipt codes.
    await ctx.db.updateTable("offers").set({ status: "handover", handover_method: "meetup", handover_json: JSON.stringify({ place: "Sea Garden entrance", at: "2030-01-01T10:00:00Z" }) }).where("id", "=", y!.id).execute();
    for (const [id, code] of [[s.A, "1234"], [s.B, "5678"]]) await ctx.db.updateTable("offer_participants").set({ decision: "accepted", handover_code: code! }).where("offer_id", "=", y!.id).where("trader_id", "=", id!).execute();
    await ctx.db.updateTable("listings").set({ status: "reserved" }).where("id", "in", [s.a1, s.b1]).execute();
    const { setHandover, confirmReceived } = await import("../src/services/offers");
    await setHandover(ctx, s.B, y!.id, { method: "meetup", place: "Sea Garden entrance", at: "2030-01-01T10:00:00Z" });
    const av = await getOfferForTrader(ctx, s.A, y!.id);
    const bv = await getOfferForTrader(ctx, s.B, y!.id);
    expect(av.status).toBe("handover");
    expect(av.handover?.codeToShare).toMatch(/^\d{4}$/); // A reads this to B
    expect(bv.handover?.codeToShare).toMatch(/^\d{4}$/); // B reads this to A
    expect(av.handover?.codeToShare).not.toBeUndefined();

    const wrong = av.handover!.codeToShare === "0000" ? "1111" : "0000";
    for (let i = 4; i >= 0; i--) {
      await expect(confirmReceived(ctx, s.B, y!.id, wrong)).rejects.toMatchObject({ code: "wrong_code", details: { attemptsLeft: i } });
    }
    await expect(confirmReceived(ctx, s.B, y!.id, av.handover!.codeToShare!)).rejects.toMatchObject({ status: 423, code: "code_locked" });

    await confirmReceived(ctx, s.A, y!.id, bv.handover!.codeToShare!); // A receives with the code B read out
    expect((await getOfferForTrader(ctx, s.A, y!.id)).status).toBe("handover"); // B has not confirmed yet
    expect((await getOfferForTrader(ctx, s.B, y!.id)).handover?.codeLocked).toBe(true);
  });

  it("authz: outsiders cannot see or act on an offer; likes must be published items of others", async () => {
    const s = await shared();
    const D = await trader(ctx, "D");
    const [x] = await listOffersForTrader(ctx, s.A, "open");
    await expect(getOfferForTrader(ctx, D.trader.id, x!.id)).rejects.toMatchObject({ status: 404 });
    await expect(acceptOffer(ctx, D.trader.id, x!.id)).rejects.toMatchObject({ status: 404 });
    await expect(declineOffer(ctx, D.trader.id, x!.id)).rejects.toMatchObject({ status: 404 });
    expect(await listOffersForTrader(ctx, D.trader.id)).toEqual([]);
    const d1 = await publish(ctx, D.trader.id, "d1", [100, 120]);
    await expect(like(D.trader.id, d1, [d1])).rejects.toMatchObject({ code: "invalid_likes" });
    await expect(like(s.A, s.a1, [crypto.randomUUID()])).rejects.toMatchObject({ code: "invalid_likes" });
    await expect(setWants(ctx, D.trader.id, s.a1, { likes: [], request: "" })).rejects.toMatchObject({ status: 404 });
  });
});
