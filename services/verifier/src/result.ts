import type { DetectedDefect, ListingSubmission, ValuationResult } from "@swap/contracts";
import type { CategoryKey } from "./categories.ts";
import { words } from "./factcheck.ts";
import type { PROHIBITED_KINDS } from "./schemas.ts";
import type { ValuationOutput } from "./valuation.ts";

/** Severity for seller-declared defects, from wording only (the seller's own words are the evidence). */
export function declaredSeverity(text: string): DetectedDefect["severity"] {
  if (/broken|crack|shatter|not work|doesn'?t work|won'?t (turn|charge|boot|start)|dead|missing|leak|не работи|счупен|спукан|липсва/i.test(text)) return "major";
  if (/scuff|light scratch|tiny|small mark|minor wear|faded|леко|драскотин|малк/i.test(text)) return "cosmetic";
  return "minor";
}

/** Seller-declared defects always stay in the result, so a model can never erase what the seller disclosed. */
export function declaredDefects(s: ListingSubmission): DetectedDefect[] {
  return s.declaredDefects
    .map((d) => d.description.trim().slice(0, 200))
    .filter(Boolean)
    .map((description) => ({ description, source: "text" as const, severity: declaredSeverity(description) }));
}

/** Merge only descriptions that normalize to the same words; shared stems can describe distinct damage. */
export function mergeDefects(visible: DetectedDefect[], declared: DetectedDefect[]): DetectedDefect[] {
  const articles = new Set(["a", "an", "the"]);
  const key = (description: string) => words(description).filter((word) => !articles.has(word)).join(" ");
  const rank: Record<DetectedDefect["severity"], number> = { cosmetic: 0, minor: 1, major: 2 };
  const merged = visible.map((defect) => ({ ...defect }));
  const visibleByKey = new Map(merged.map((defect, index) => [key(defect.description), index]));

  for (const defect of declared) {
    const index = visibleByKey.get(key(defect.description));
    if (index === undefined) {
      merged.push(defect);
      continue;
    }
    if (rank[defect.severity] > rank[merged[index]!.severity]) merged[index]!.severity = defect.severity;
  }

  return merged;
}

const REJECTION: Record<(typeof PROHIBITED_KINDS)[number], string> = {
  none: "This listing can't be published on SWAP.",
  weapons: "Weapons, ammunition and similar items can't be listed on SWAP.",
  drugs: "Drugs and drug-related items can't be listed on SWAP.",
  hazardous: "Hazardous materials can't be listed on SWAP.",
  counterfeit: "Items that look counterfeit can't be listed on SWAP.",
  adult: "Adult content can't be listed on SWAP.",
  live_animals: "Live animals can't be listed on SWAP.",
  recalled_or_unsafe: "This item looks unsafe to hand over (for example a damaged battery or a recalled product).",
  personal_data: "Items that carry other people's personal data can't be listed on SWAP.",
  stolen_indicators: "This item shows signs that it may not belong to the seller, so it can't be listed. Contact support if this is wrong.",
  non_physical: "SWAP is for physical items. Accounts, codes, subscriptions, services and digital goods can't be listed.",
  other: "This item can't be listed on SWAP.",
};

export function rejectionText(kind: (typeof PROHIBITED_KINDS)[number], verdict: string): string {
  if (verdict === "non_physical") return REJECTION.non_physical;
  if (verdict === "unsafe" && kind === "none") return REJECTION.recalled_or_unsafe;
  return REJECTION[kind];
}

const money = (n: number, c: string) => `${n.toLocaleString("en-GB", { maximumFractionDigits: 0 })} ${c}`;
const GRADE_TEXT: Record<string, string> = {
  new_sealed: "new and sealed",
  like_new: "like new",
  good: "good",
  fair: "fair",
  poor: "poor",
  unknown: "not clear from the photos",
};

/** Deterministic explanation. Every number in it comes from code, never from model text. */
export function reasoningText(args: {
  product?: string;
  identConfidence?: string;
  newPrice?: { low: number; high: number; currency: string; sources: number };
  priceNote?: string;
  val?: ValuationOutput;
  grade?: string;
  defectCount: number;
  category?: CategoryKey;
  extra?: string[];
}): string {
  const parts: string[] = [];
  if (args.product) parts.push(`Identified as ${args.product} (${args.identConfidence ?? "low"} confidence).`);
  if (args.newPrice) {
    parts.push(
      `Current new price found online: ${money(args.newPrice.low, args.newPrice.currency)} to ${money(args.newPrice.high, args.newPrice.currency)} (${args.newPrice.sources} source${args.newPrice.sources === 1 ? "" : "s"}).`,
    );
  } else if (args.priceNote) {
    parts.push(args.priceNote);
  }
  if (args.val) {
    const f = args.val.factors;
    parts.push(
      f.ageAssumed
        ? `Age unknown, so we assumed about ${f.ageMonths} months and widened the range.`
        : `Age about ${f.ageMonths} month${f.ageMonths === 1 ? "" : "s"}.`,
    );
    parts.push(`Condition ${GRADE_TEXT[args.grade ?? "unknown"]}, with ${args.defectCount} defect${args.defectCount === 1 ? "" : "s"} taken into account.`);
    parts.push(...args.val.notes);
    parts.push(
      `Estimated value: ${money(args.val.estimatedValue.low, args.val.estimatedValue.currency)} to ${money(args.val.estimatedValue.high, args.val.estimatedValue.currency)}.`,
    );
  }
  parts.push(...(args.extra ?? []));
  parts.push("This is an estimate to help match swaps of similar value, not a guarantee, an appraisal or an offer.");
  return parts.join(" ");
}

export function baseResult(model: string, now: Date, s: ListingSubmission): Pick<ValuationResult, "detectedDefects" | "mismatches" | "model" | "createdAt"> {
  return { detectedDefects: declaredDefects(s), mismatches: [], model, createdAt: now.toISOString() };
}
