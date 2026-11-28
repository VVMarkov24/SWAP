import type { ValuationProvider } from "@swap/contracts";
import type { Config } from "../config";
import { MockValuationProvider } from "./mock";

/**
 * The single place the valuation provider is chosen from configuration.
 * To wire the real verifier (services/verifier): add a branch below that returns its ValuationProvider and
 * allow the value in config.ts. Nothing else in the API knows which provider is running.
 */
export function createValuationProvider(config: Pick<Config, "valuationProvider">): ValuationProvider {
  switch (config.valuationProvider) {
    case "mock":
      return new MockValuationProvider();
    case "verifier":
      throw new Error("VALUATION_PROVIDER=verifier is not wired yet (services/verifier). Use VALUATION_PROVIDER=mock.");
  }
}
