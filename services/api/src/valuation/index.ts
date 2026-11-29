import type { ValuationProvider } from "@swap/contracts";
import { AnthropicLlmClient, ClaudeValuationProvider, type LlmClient, type VideoFrameExtractor, type DailyLedger } from "@swap/verifier";
import type { Config } from "../config";
import { MockValuationProvider } from "./mock";

/** Select once at startup; tests can replay model calls through the real verification pipeline. */
export function createValuationProvider(
  config: Pick<Config, "valuationProvider" | "verifier">,
  deps: { llm?: LlmClient; extractVideoFrames?: VideoFrameExtractor; ledger?: DailyLedger; now?: () => Date } = {},
): ValuationProvider {
  switch (config.valuationProvider) {
    case "mock":
      return new MockValuationProvider();
    case "verifier":
      if (!config.verifier) throw new Error("Verifier configuration is missing. Load configuration with loadConfig().");
      return new ClaudeValuationProvider({
        config: config.verifier.config,
        llm: deps.llm ?? new AnthropicLlmClient(config.verifier.apiKey),
        extractVideoFrames: deps.extractVideoFrames,
        ledger: deps.ledger,
        now: deps.now,
      });
  }
}
