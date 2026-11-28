import type Anthropic from "@anthropic-ai/sdk";

/**
 * Anthropic first-party list prices in USD per million tokens (claude-api skill, cached 2026-11-03).
 * Cache writes are the 5-minute TTL rate (1.25x input). Re-check before budgeting on these numbers.
 */
type Rate = { input: number; output: number; cacheRead: number; cacheWrite: number };
type ModelPrice = Rate & { longContext?: { thresholdTokens: number } & Rate };

const PRICES: Record<string, ModelPrice> = {
  "claude-opus-5-5": { input: 4, output: 20, cacheRead: 0.2, cacheWrite: 5 },
  "claude-sonnet-5-5": { input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2.5 },
  "claude-haiku-5-5": {
    input: 0.1,
    output: 0.5,
    cacheRead: 0.01,
    cacheWrite: 0.125,
    longContext: { thresholdTokens: 100_000, input: 0.5, output: 2.5, cacheRead: 0.05, cacheWrite: 0.625 },
  },
};

/** $10 per 1,000 searches. Web fetch has no per-call fee (tokens only). */
export const WEB_SEARCH_USD = 0.01;

export class UnknownModelPriceError extends Error {
  constructor(model: string) {
    super(`No price configured for model "${model}". Add it to src/pricing.ts before using it (budgets fail closed).`);
    this.name = "UnknownModelPriceError";
  }
}

export function priceFor(model: string): ModelPrice {
  const p = PRICES[model];
  if (!p) throw new UnknownModelPriceError(model);
  return p;
}

function rateFor(model: string, promptTokens: number): Rate {
  const p = priceFor(model);
  return p.longContext && promptTokens > p.longContext.thresholdTokens ? p.longContext : p;
}

/** Actual cost of a finished call, from the usage block the API returned. */
export function costOfUsage(model: string, usage: Anthropic.Usage): number {
  const cacheRead = usage.cache_read_input_tokens ?? 0;
  const cacheWrite = usage.cache_creation_input_tokens ?? 0;
  const prompt = usage.input_tokens + cacheRead + cacheWrite;
  const r = rateFor(model, prompt);
  const tokens =
    (usage.input_tokens * r.input + usage.output_tokens * r.output + cacheRead * r.cacheRead + cacheWrite * r.cacheWrite) / 1e6;
  const searches = usage.server_tool_use?.web_search_requests ?? 0;
  return tokens + searches * WEB_SEARCH_USD;
}

/** Upper bound for a call that has not run yet (all input uncached, full max_tokens, every search used). */
export function worstCaseCost(model: string, inputTokens: number, maxOutputTokens: number, searches = 0): number {
  const r = rateFor(model, inputTokens);
  return (inputTokens * r.input + maxOutputTokens * r.output) / 1e6 + searches * WEB_SEARCH_USD;
}
