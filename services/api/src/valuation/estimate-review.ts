import type { Money, ValuationResult } from "@swap/contracts";

export type EstimateReviewOutcome = "plausible" | "not_supported" | "inconclusive";
export type EstimateReview = { outcome: EstimateReviewOutcome; rationale: string };

type EstimateReviewInput = {
  current: ValuationResult;
  fresh: ValuationResult;
  reportedEstimate?: Money;
};

const RANK = { low: 0, medium: 1, high: 2 } as const;

function credible(result: ValuationResult): boolean {
  return result.status === "ok"
    && result.model !== "mock"
    && result.estimatedValue !== undefined
    && result.confidence !== "low"
    && (result.identifiedProduct?.confidence ?? "low") !== "low"
    && (result.currentNewPrice?.sources.length ?? 0) > 0;
}

function materialDifference(current: { low: number; high: number }, fresh: { low: number; high: number }): boolean {
  const overlap = current.low <= fresh.high && fresh.low <= current.high;
  const currentMid = (current.low + current.high) / 2;
  const freshMid = (fresh.low + fresh.high) / 2;
  return !overlap && Math.abs(freshMid - currentMid) / Math.max(currentMid, 1) > 0.2;
}

function aligns(amount: number, range: { low: number; high: number }): boolean {
  const margin = (range.high - range.low) * 0.1;
  return amount >= range.low - margin && amount <= range.high + margin;
}

/**
 * Compares the published estimate with a fresh, evidence-backed valuation.
 * Reporter prose is intentionally absent from this deterministic decision.
 */
export function assessEstimateReport({ current, fresh, reportedEstimate }: EstimateReviewInput): EstimateReview {
  if (!credible(current) || !credible(fresh)) {
    return { outcome: "inconclusive", rationale: "A reliable fresh comparison was not available." };
  }
  const currentValue = current.estimatedValue!;
  const freshValue = fresh.estimatedValue!;
  if (currentValue.currency !== freshValue.currency
    || (reportedEstimate && reportedEstimate.currency !== freshValue.currency)
    || RANK[fresh.identifiedProduct?.confidence ?? "low"] < RANK.medium) {
    return { outcome: "inconclusive", rationale: "The fresh assessment does not provide a comparable product and currency." };
  }

  const changed = materialDifference(currentValue, freshValue);
  const reportMatchesFresh = reportedEstimate ? aligns(reportedEstimate.amount, freshValue) : false;
  const reportMatchesCurrent = reportedEstimate ? aligns(reportedEstimate.amount, currentValue) : false;
  if (changed && (!reportedEstimate || (reportMatchesFresh && !reportMatchesCurrent))) {
    return {
      outcome: "plausible",
      rationale: `Fresh grounded evidence supports ${freshValue.low}–${freshValue.high} ${freshValue.currency}, materially different from the published ${currentValue.low}–${currentValue.high} ${currentValue.currency}.`,
    };
  }
  if (!changed && (!reportedEstimate || (reportMatchesCurrent && reportMatchesFresh))) {
    return {
      outcome: "not_supported",
      rationale: `Fresh grounded evidence supports ${freshValue.low}–${freshValue.high} ${freshValue.currency}, consistent with the published estimate.`,
    };
  }
  return { outcome: "inconclusive", rationale: "The fresh evidence does not clearly support or rule out the reported estimate." };
}
