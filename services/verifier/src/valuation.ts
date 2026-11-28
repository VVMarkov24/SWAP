import type { DetectedDefect, MoneyRange } from "@swap/contracts";
import { CATEGORY_PARAMS, type CategoryKey } from "./categories.ts";
import { roundPrice } from "./currency.ts";

/**
 * Deterministic valuation. The model never does this arithmetic: it only supplies identification,
 * condition grade and visible defects. Prices come from grounded web offers or the seller's own
 * purchase price. Seller free text cannot reach this function.
 */

export type Confidence = "low" | "medium" | "high";
export type ConditionGrade = "new_sealed" | "like_new" | "good" | "fair" | "poor" | "unknown";

export type ValuationInput = {
  category: CategoryKey;
  currency: string;
  /** Grounded current new price (already converted to `currency`). */
  newPrice?: { low: number; high: number; sourceCount: number; domainCount: number };
  /** Seller-declared purchase price, converted to `currency`. Unverified. */
  declaredPurchase?: number;
  /** Grounded launch/list price, if the search found one. */
  launchPrice?: number;
  ageMonths?: number;
  grade: ConditionGrade;
  defects: Pick<DetectedDefect, "severity">[];
  identificationConfidence: Confidence;
  /** Caps confidence at medium. */
  capAtMedium: boolean;
};

export type ValuationOutput = {
  estimatedValue: MoneyRange;
  estimatedPurchasePrice?: MoneyRange;
  confidence: Confidence;
  factors: {
    reference: number;
    referenceKind: "web_new_price" | "declared_purchase_price";
    depreciation: number;
    usedMarket: number;
    condition: number;
    ageMonths: number;
    ageAssumed: boolean;
    halfWidth: number;
  };
  notes: string[];
};

const GRADE_FACTOR: Record<ConditionGrade, number> = {
  new_sealed: 1,
  like_new: 0.95,
  good: 0.85,
  fair: 0.7,
  poor: 0.5,
  unknown: 0.8,
};
const DEFECT_FACTOR = { cosmetic: 0.97, minor: 0.9, major: 0.7 } as const;
const MIN_CONDITION = 0.25;
const RANK: Record<Confidence, number> = { low: 0, medium: 1, high: 2 };
const BY_RANK: Confidence[] = ["low", "medium", "high"];

export function minConfidence(...cs: Confidence[]): Confidence {
  return BY_RANK[Math.min(...cs.map((c) => RANK[c]))]!;
}
function lower(c: Confidence): Confidence {
  return BY_RANK[Math.max(0, RANK[c] - 1)]!;
}

export function depreciationFactor(category: CategoryKey, ageMonths: number): number {
  const p = CATEGORY_PARAMS[category];
  const years = Math.max(0, ageMonths) / 12;
  const v = years <= 1 ? 1 - p.firstYearDrop * years : (1 - p.firstYearDrop) * Math.pow(1 - p.annualDrop, years - 1);
  return Math.max(p.floor, v);
}

export function conditionFactor(grade: ConditionGrade, defects: Pick<DetectedDefect, "severity">[]): number {
  const fromDefects = defects.reduce((f, d) => f * DEFECT_FACTOR[d.severity], 1);
  // The worse of the two signals wins, so a model cannot grade "like new" over a disclosed major defect.
  return Math.max(MIN_CONDITION, Math.min(GRADE_FACTOR[grade], fromDefects));
}

/** Returns undefined when there is no price reference at all (we never invent one). */
export function valuate(input: ValuationInput): ValuationOutput | undefined {
  const p = CATEGORY_PARAMS[input.category];
  const notes: string[] = [];

  let reference: number;
  let referenceKind: ValuationOutput["factors"]["referenceKind"];
  let refCap: number;
  let priceConfidence: Confidence;
  if (input.newPrice) {
    reference = (input.newPrice.low + input.newPrice.high) / 2;
    referenceKind = "web_new_price";
    refCap = input.newPrice.high;
    priceConfidence = input.newPrice.domainCount >= 2 ? "high" : "medium";
  } else if (input.declaredPurchase && input.declaredPurchase > 0) {
    reference = input.declaredPurchase;
    referenceKind = "declared_purchase_price";
    refCap = input.declaredPurchase;
    priceConfidence = "low";
    notes.push("No reliable current price was found online, so the estimate starts from the purchase price you entered, which we could not verify.");
  } else {
    return undefined;
  }

  const ageAssumed = input.ageMonths === undefined;
  const ageMonths = ageAssumed ? p.defaultAgeMonths : input.ageMonths!;
  const sealed = input.grade === "new_sealed";
  const depreciation = sealed && ageMonths <= 12 ? 1 : depreciationFactor(input.category, ageMonths);
  const usedMarket = sealed ? 1 : p.usedMarketFactor;
  const condition = conditionFactor(input.grade, input.defects);

  let mid = reference * depreciation * usedMarket * condition;
  mid = Math.min(mid, refCap); // a used item is never worth more than new
  mid = Math.max(mid, Math.max(1, reference * 0.02));

  let confidence = minConfidence(input.identificationConfidence, priceConfidence);
  if (input.grade === "unknown") confidence = lower(confidence);
  if (ageAssumed) confidence = lower(confidence);
  if (p.volatile) confidence = minConfidence(confidence, "medium");
  if (input.capAtMedium) confidence = minConfidence(confidence, "medium");

  let halfWidth = { high: 0.12, medium: 0.2, low: 0.3 }[confidence];
  if (ageAssumed) halfWidth += 0.1;
  if (input.newPrice) {
    const spread = (input.newPrice.high - input.newPrice.low) / (2 * reference);
    halfWidth += Math.min(0.15, spread / 2);
  }
  if (p.volatile) halfWidth += 0.1;
  halfWidth = Math.min(halfWidth, 0.6);

  const low = roundPrice(Math.max(1, mid * (1 - halfWidth)));
  const high = Math.max(low, roundPrice(Math.min(refCap, mid * (1 + halfWidth))));

  let estimatedPurchasePrice: MoneyRange | undefined;
  if (input.declaredPurchase === undefined && input.newPrice) {
    if (input.launchPrice) {
      estimatedPurchasePrice = {
        low: roundPrice(Math.min(input.launchPrice, input.newPrice.low)),
        high: roundPrice(Math.max(input.launchPrice, input.newPrice.high)),
        currency: input.currency,
      };
    } else {
      const adj = Math.min(1.5, Math.max(0.6, 1 + p.pastPricePerYear * (ageMonths / 12)));
      estimatedPurchasePrice = {
        low: roundPrice(input.newPrice.low * adj * 0.9),
        high: roundPrice(input.newPrice.high * adj * 1.1),
        currency: input.currency,
      };
    }
  }

  return {
    estimatedValue: { low, high, currency: input.currency },
    estimatedPurchasePrice,
    confidence,
    factors: { reference, referenceKind, depreciation, usedMarket, condition, ageMonths, ageAssumed, halfWidth },
    notes,
  };
}

/** Age in whole months from purchaseDate (YYYY-MM or YYYY-MM-DD) or usageMonths. Invalid or future dates are ignored. */
export function ageInMonths(purchaseDate: string | undefined, usageMonths: number | undefined, now: Date): number | undefined {
  if (purchaseDate) {
    const m = /^(\d{4})-(\d{2})(?:-(\d{2}))?$/.exec(purchaseDate.trim());
    if (m) {
      const y = Number(m[1]);
      const mo = Number(m[2]);
      if (mo >= 1 && mo <= 12 && y >= 1900) {
        const months = (now.getUTCFullYear() - y) * 12 + (now.getUTCMonth() + 1 - mo);
        if (months >= 0) return months;
      }
    }
  }
  if (usageMonths !== undefined && Number.isFinite(usageMonths) && usageMonths >= 0 && usageMonths < 1200) return Math.round(usageMonths);
  return undefined;
}
