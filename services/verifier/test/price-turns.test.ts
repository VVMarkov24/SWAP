import type Anthropic from "@anthropic-ai/sdk";
import { beforeAll, describe, expect, it } from "vitest";
import { ValuationBudget, DailyLedger } from "../src/budget.ts";
import { loadConfig } from "../src/config.ts";
import { runPricePass } from "../src/passes/prices.ts";
import { ClaudeValuationProvider } from "../src/pipeline.ts";
import { VideoDecoderUnavailableError } from "../src/video.ts";
import { silentLogger } from "../src/log.ts";
import { ReplayLlm, SHOPS, SHOP_OFFERS, makeImages, msg, priceMsg, submission, vision, visionMsg } from "./helpers.ts";

let mediaRoot = "";
beforeAll(async () => { mediaRoot = await makeImages(); });

const target = { productName: "Sony WH-1000XM5 wireless headphones", brand: "Sony", model: "WH-1000XM5", market: "BG", currency: "EUR" };
const now = () => new Date("2026-11-28T10:00:00Z");

function makeBudget() {
  const cfg = loadConfig();
  return new ValuationBudget(cfg.budget.perValuationUsd, "owner", new DailyLedger(now), cfg.budget.perOwnerPerDayUsd, cfg.budget.globalPerDayUsd);
}

function searchError(code = "unavailable") {
  return {
    type: "web_search_tool_result",
    tool_use_id: "srv_error",
    content: { type: "web_search_tool_result_error", error_code: code },
  };
}

function priceTurn(content: unknown[], stop: Anthropic.StopReason = "end_turn") {
  return msg(content, stop);
}

describe("price search turns", () => {
  it("continues a paused search with the unchanged assistant blocks and same tools, then grounds all turns", async () => {
    const final = priceMsg([SHOPS[0]!], [SHOP_OFFERS[0]!]);
    const first = priceTurn([{ type: "server_tool_use", id: "srv_1", name: "web_search", input: { query: "Sony" } }], "pause_turn");
    const second = priceTurn([
      { type: "server_tool_use", id: "srv_f1", name: "web_fetch", input: { url: SHOPS[0]!.url } },
      { type: "text", text: "The product page is available. I am checking its current price." },
    ], "pause_turn");
    const replay = new ReplayLlm({ prices: [first], prices_continue: [second, final] });
    const cfg = loadConfig();
    const result = await runPricePass(replay, makeBudget(), cfg, target, new AbortController().signal, now);

    expect(result.offers).toHaveLength(1);
    expect(result.offers[0]!.url).toBe(SHOPS[0]!.url);
    expect(replay.calls).toHaveLength(3);
    expect(replay.calls[1]!.params.tools).toEqual(replay.calls[0]!.params.tools);
    expect(replay.calls[2]!.params.tools).toEqual(replay.calls[0]!.params.tools);
    expect(replay.calls[1]!.params.messages[1]).toEqual({ role: "assistant", content: first.content });
    expect(replay.calls[2]!.params.messages[2]).toEqual({ role: "assistant", content: second.content });
  });

  it("does not repair or publish a partial JSON response after continuation exhaustion", async () => {
    const partial = priceTurn([{ type: "text", text: '{"offers":[{"url":"https://shop.example/item","price":349' }], "pause_turn");
    const replay = new ReplayLlm({ prices: [partial], prices_continue: [partial] });
    const cfg = { ...loadConfig(), maxPauseContinuations: 1 };
    const result = await runPricePass(replay, makeBudget(), cfg, target, new AbortController().signal, now);

    expect(result).toEqual({ offers: [], rejected: [], failure: "incomplete" });
    expect(replay.count()).toBe(2);
  });

  it.each(["max_tokens", "tool_use", "model_context_window_exceeded"] as const)("does not treat %s as a complete price report", async (stop) => {
    const replay = new ReplayLlm({ prices: [priceTurn([{ type: "text", text: `{"offers":[],"launchPrice":null}` }], stop)] });
    const result = await runPricePass(replay, makeBudget(), loadConfig(), target, new AbortController().signal, now);
    expect(result.failure).toBe("incomplete");
    expect(replay.count("prices_repair")).toBe(0);
  });

  it("keeps end_turn JSON repair enabled", async () => {
    const replay = new ReplayLlm({
      prices: [priceTurn([{ type: "text", text: "Here are the retail prices, but my JSON was truncated." }])],
      prices_repair: [msg([{ type: "text", text: JSON.stringify({ offers: [], launchPrice: null }) }])],
    });
    const result = await runPricePass(replay, makeBudget(), loadConfig(), target, new AbortController().signal, now);
    expect(result.failure).toBe("no_offers");
    expect(replay.count("prices_repair")).toBe(1);
  });

  it("marks provider tool errors transient when they produce no grounded prices", async () => {
    const errorResponse = priceTurn([
      searchError(),
      { type: "text", text: 'No reliable offer was found. ```json\n{"offers":[],"launchPrice":null}\n```' },
    ]);
    const llm = new ReplayLlm({ vision: [visionMsg(vision()), visionMsg(vision())], prices: [errorResponse, errorResponse] });
    const cfg = loadConfig({ VERIFIER_MEDIA_ROOT: mediaRoot });
    const provider = new ClaudeValuationProvider({ config: cfg, llm, now, logger: silentLogger, extractVideoFrames: async () => { throw new VideoDecoderUnavailableError(); } });
    const s = submission({ listingId: "tool-error-no-cache", media: submission().media.filter((asset) => asset.kind === "photo") });

    const first = await provider.valuate(s);
    const second = await provider.valuate(s);

    expect(first.status).toBe("needs_more_info");
    expect(second.status).toBe("needs_more_info");
    expect(llm.count("vision")).toBe(2);
    expect(llm.count("prices")).toBe(2);
  });
});
