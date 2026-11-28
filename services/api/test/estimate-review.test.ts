import { describe, expect, it } from "vitest";
import type { ValuationResult } from "@swap/contracts";
import { assessEstimateReport } from "../src/valuation/estimate-review.ts";

function result(low: number, high: number, options: Partial<ValuationResult> = {}): ValuationResult {
  return {
    status: "ok",
    identifiedProduct: { brand: "Sony", model: "WH-1000XM5", confidence: "high" },
    currentNewPrice: {
      low: 349,
      high: 359,
      currency: "EUR",
      sources: [{ title: "Sony headphones", url: "https://shop.example/item", retrievedAt: "2026-11-28" }],
    },
    estimatedValue: { low, high, currency: "EUR" },
    confidence: "high",
    reasoning: "",
    detectedDefects: [],
    mismatches: [],
    model: "verifier",
    createdAt: "2026-11-28T10:00:00Z",
    ...options,
  };
}

describe("estimate report review", () => {
  it("flags a materially different fresh estimate when the reported amount matches it", () => {
    const review = assessEstimateReport({
      current: result(150, 180),
      fresh: result(260, 290),
      reportedEstimate: { amount: 275, currency: "EUR" },
    });
    expect(review.outcome).toBe("plausible");
  });

  it("does not support a reported amount that conflicts with credible fresh evidence", () => {
    const review = assessEstimateReport({
      current: result(150, 180),
      fresh: result(260, 290),
      reportedEstimate: { amount: 165, currency: "EUR" },
    });
    expect(review.outcome).toBe("inconclusive");
  });

  it("classifies a report as unsupported when fresh evidence confirms the current range", () => {
    const review = assessEstimateReport({
      current: result(150, 180),
      fresh: result(155, 185),
      reportedEstimate: { amount: 170, currency: "EUR" },
    });
    expect(review.outcome).toBe("not_supported");
  });

  it.each([
    { fresh: result(260, 290, { status: "needs_more_info" }), reportedEstimate: { amount: 275, currency: "EUR" } },
    { fresh: result(260, 290, { currentNewPrice: undefined }), reportedEstimate: { amount: 275, currency: "EUR" } },
    { fresh: result(260, 290, { model: "mock" }), reportedEstimate: { amount: 275, currency: "EUR" } },
    { fresh: result(260, 290), reportedEstimate: { amount: 275, currency: "BGN" } },
  ])("returns inconclusive when evidence or currencies are not comparable", ({ fresh, reportedEstimate }) => {
    const review = assessEstimateReport({ current: result(150, 180), fresh, reportedEstimate });
    expect(review.outcome).toBe("inconclusive");
  });

  it("requires a confident product identity from the fresh verifier", () => {
    const review = assessEstimateReport({
      current: result(150, 180),
      fresh: result(260, 290, { identifiedProduct: { model: "unknown", confidence: "low" } }),
    });
    expect(review.outcome).toBe("inconclusive");
  });
});
