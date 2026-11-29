import { readFile, rm } from "node:fs/promises";
import { join, resolve } from "node:path";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";
import { VideoDecoderUnavailableError, type VideoFrameExtractor } from "@swap/verifier";
import { createContext } from "../src/bootstrap";
import { loadConfig } from "../src/config";
import { buildApp } from "../src/http/app";
import { drainJobs } from "../src/jobs/valuation";
import { createValuationProvider } from "../src/valuation";
import { MediaError, prepareImage } from "../../verifier/src/media.ts";
import { ReplayLlm, SHOPS, SHOP_OFFERS, makeImages, polishMsg, priceMsg, vision, visionMsg } from "../../verifier/test/helpers.ts";
import { multipartBody, tmpDir } from "./helpers/fixtures";

let imageDir: string;
beforeAll(async () => { imageDir = await makeImages(); });
afterAll(async () => { await rm(imageDir, { recursive: true, force: true }); });

const description = "Sony WH-1000XM5 headphones, bought in September 2025. Comes with the case and cable. Small scuff on the headband.";
// The extraction adapter replaces decoding. Upload validation still checks the container signature.
const videoBytes = Buffer.from("0000ftypisom000000000000000000000000");

describe("API with real verifier pipeline and offline model replay", () => {
  it("requires credentials for real verification and keeps mock startup offline", () => {
    expect(() => loadConfig({ VALUATION_PROVIDER: "verifier" })).toThrow(/ANTHROPIC_API_KEY/);
    expect(loadConfig({}).valuation.timeoutMs).toBe(60_000);
    expect(loadConfig({}).valuationProvider).toBe("mock");
    expect(() => loadConfig({ NODE_ENV: "production" })).toThrow(/VALUATION_PROVIDER=verifier.*NODE_ENV=production/);
    expect(() => loadConfig({ NODE_ENV: "production", VALUATION_PROVIDER: "mock" })).toThrow(/VALUATION_PROVIDER=verifier.*NODE_ENV=production/);
    expect(loadConfig({ NODE_ENV: "production", VALUATION_PROVIDER: "verifier", ANTHROPIC_API_KEY: "offline-replay" }).valuationProvider).toBe("verifier");
    const config = loadConfig({ VALUATION_PROVIDER: "verifier", ANTHROPIC_API_KEY: "offline-replay" });
    expect(config.valuation.timeoutMs).toBeGreaterThan(config.verifier!.config.timeouts.deadlineMs);
    expect(config.verifier!.config.media.root).toBe(resolve(config.uploadDir));
  });

  it.each(["server-only", "server-preferred", "client-fallback", "invalid-video"])("uploaded media → grounded estimate → owner approval (%s)", async (mode) => {
    const clientFrames = mode !== "server-only";
    const dir = tmpDir();
    const config = loadConfig({
      DATABASE_URL: `sqlite:${join(dir, "test.db")}`, UPLOAD_DIR: join(dir, "uploads"),
      VALUATION_PROVIDER: "verifier", ANTHROPIC_API_KEY: "offline-replay", LOG_LEVEL: "silent",
      VALUATION_MAX_ATTEMPTS: "1", VERIFIER_MAX_USD_PER_VALUATION: "3",
    });
    const visionResponses: ReturnType<typeof visionMsg>[] = [];
    const llm = new ReplayLlm({ vision: visionResponses, prices: [priceMsg(SHOPS, SHOP_OFFERS)], polish: [polishMsg(description)] });
    const extraction = vi.fn<VideoFrameExtractor>(async (asset, cfg, signal) => {
      expect(asset.uri.startsWith(config.uploadDir + "/")).toBe(true);
      expect(await readFile(asset.uri)).toEqual(videoBytes);
      if (mode === "client-fallback") throw new VideoDecoderUnavailableError();
      if (mode === "invalid-video") throw new MediaError(asset.id, "unreadable");
      return [await prepareImage({ id: `${asset.id}:frame:1`, kind: "video_frame", mimeType: "image/png", uri: join(imageDir, "f1.png"), sourceVideoId: asset.id, atSeconds: 1 }, { ...cfg, root: imageDir }, signal)];
    });
    const ctx = await createContext(config, { provider: createValuationProvider(config, { llm, extractVideoFrames: extraction }) });
    const app = await buildApp(ctx);
    try {
      const auth = (await app.inject({ method: "POST", url: "/auth/device", payload: { displayName: "Ana" } })).json();
      const other = (await app.inject({ method: "POST", url: "/auth/device", payload: { displayName: "Boris" } })).json();
      const headers = { authorization: `Bearer ${auth.token}` };
      const created = (await app.inject({ method: "POST", url: "/listings", headers, payload: {
        title: "Sony WH-1000XM5 headphones", category: "tech", brand: "Sony", model: "WH-1000XM5",
        description, purchasePrice: { amount: 399, currency: "EUR" }, usageMonths: 14,
        declaredDefects: [{ description: "Small scuff on the headband" }],
      } })).json();
      const upload = async (fields: Record<string, string>, data: Buffer, type: string, name: string) => {
        const body = multipartBody(fields, { name, data, type });
        const response = await app.inject({ method: "POST", url: `/listings/${created.id}/media`, headers: { ...headers, ...body.headers }, payload: body.payload });
        expect(response.statusCode).toBe(201);
        return response.json();
      };
      const video = await upload({ kind: "video" }, videoBytes, "video/mp4", "item.mp4");
      let defectMediaId = `${video.id}:frame:1`;
      if (clientFrames) {
        await upload({ kind: "photo" }, await readFile(join(imageDir, "p1.png")), "image/png", "item.png");
        const frame = await upload({ kind: "video_frame", sourceVideoId: video.id, atSeconds: "2" }, await readFile(join(imageDir, "f1.png")), "image/png", "frame.png");
        if (mode === "client-fallback") defectMediaId = frame.id;
      }
      visionResponses.push(visionMsg(vision({ visibleDefects: [{ description: "small scuff on the headband", severity: "cosmetic", mediaId: defectMediaId }] })));
      expect((await app.inject({ method: "POST", url: `/listings/${created.id}/submit`, headers })).statusCode).toBe(202);
      await drainJobs(ctx);
      const mine = (await app.inject({ method: "GET", url: `/listings/${created.id}`, headers })).json();
      if (mode === "invalid-video") {
        expect(mine.status).toBe("needs_more_info");
        expect(llm.calls).toHaveLength(0);
        expect((await app.inject({ method: "POST", url: `/listings/${created.id}/approve`, headers, payload: {} })).statusCode).toBe(409);
        return;
      }
      expect(mine.status).toBe("awaiting_owner_approval");
      expect(mine.valuation.currentNewPrice.sources).toHaveLength(3);
      expect(mine.valuation.estimatedValue.high).toBeLessThan(mine.valuation.currentNewPrice.high);
      expect(mine.valuation.detectedDefects).toContainEqual(expect.objectContaining({ source: "video", mediaId: mode === "client-fallback" ? defectMediaId : video.id }));
      expect(mine.valuation.suggestedDescription).toBe(description);
      expect(extraction).toHaveBeenCalledTimes(1);
      expect(mine.valuation.reasoning.includes("still frames supplied by the app")).toBe(mode === "client-fallback");
      expect(llm.calls.map((call) => call.purpose)).toEqual(["vision", "prices", "polish"]);
      const modelPayload = JSON.stringify(llm.calls[0]!.params.messages);
      expect(modelPayload).toContain("image/jpeg");
      expect(modelPayload).not.toContain(config.uploadDir);
      expect(modelPayload).not.toContain(auth.trader.id);
      expect((await app.inject({ method: "GET", url: `/listings/${created.id}`, headers: { authorization: `Bearer ${other.token}` } })).statusCode).toBe(404);
      const notifications = (await app.inject({ method: "GET", url: "/me/notifications", headers })).json();
      expect(notifications.items.some((item: { type: string }) => item.type === "valuation_ready")).toBe(true);
      expect((await app.inject({ method: "POST", url: `/listings/${created.id}/approve`, headers, payload: { useSuggestedDescription: clientFrames } })).json().status).toBe("published");
      const published = (await app.inject({ method: "GET", url: `/listings/${created.id}`, headers: { authorization: `Bearer ${other.token}` } })).json();
      expect(published.estimatedValue.isEstimate).toBe(true);
      expect(published.purchasePrice).toBeUndefined();
      expect(published.valuation).toBeUndefined();
    } finally {
      await app.close();
      await ctx.db.destroy();
      await rm(dir, { recursive: true, force: true });
    }
  });
});
