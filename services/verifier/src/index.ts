import type { ValuationProvider } from "@swap/contracts";
import { loadConfig } from "./config.ts";
import { AnthropicLlmClient, type LlmClient } from "./llm.ts";
import { MockValuationProvider } from "./mock.ts";
import { ClaudeValuationProvider, type PipelineDeps } from "./pipeline.ts";

export { BudgetExceededError, DailyLedger } from "./budget.ts";
export { loadConfig, type VerifierConfig } from "./config.ts";
export { AnthropicLlmClient, VerifierUnavailableError, type LlmCall, type LlmClient } from "./llm.ts";
export { MockValuationProvider } from "./mock.ts";
export { ClaudeValuationProvider, type RunMeta } from "./pipeline.ts";
export { UnknownModelPriceError } from "./pricing.ts";
export { extractVideoFrames, VideoDecoderUnavailableError, type VideoFrameExtractor } from "./video.ts";

export type VerifierProvider = ValuationProvider & { readonly kind: "claude" | "mock" };

/**
 * Factory for the API. Real provider when ANTHROPIC_API_KEY is set, deterministic mock otherwise.
 * Throws on invalid configuration (for example a model id with no known price): budgets fail closed.
 *
 *   const verifier = createValuationProvider(process.env, { onRunComplete: (m) => saveSpend(m) });
 *   const result = await verifier.valuate(submission, { signal });
 *
 * `valuate` resolves with a ValuationResult for every content outcome (ok / needs_more_info / rejected).
 * It rejects with VerifierUnavailableError for transient failures (network, rate limit, deadline),
 * which the API should retry later, and with the caller's abort reason if the signal fires.
 */
export function createValuationProvider(
  env: Record<string, string | undefined> = process.env,
  deps: Omit<PipelineDeps, "config" | "llm"> & { llm?: LlmClient } = {},
): VerifierProvider {
  const config = loadConfig(env);
  const key = env.ANTHROPIC_API_KEY?.trim();
  if (!key && !deps.llm) return new MockValuationProvider({ defaultMarket: config.defaultMarket, now: deps.now });
  return new ClaudeValuationProvider({ ...deps, config, llm: deps.llm ?? new AnthropicLlmClient(key!) });
}
