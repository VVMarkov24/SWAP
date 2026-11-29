import type {
  DetectedDefect,
  ListingSubmission,
  MoneyRange,
  ValuationProvider,
  ValuationResult,
} from "@swap/contracts";

/** Rough new-price anchors (EUR) per category. Mock only: there is no web search behind these numbers. */
const BASE_NEW_PRICE: Record<string, number> = {
  tech: 150,
  books: 20,
  fashion: 70,
  home: 40,
  games: 40,
  sport: 80,
  music: 50,
  collectibles: 45,
  beauty: 25,
  other: 40,
};

const RANGE_HALF_WIDTH = { high: 0.12, medium: 0.2, low: 0.35 } as const;

function fnv1a(s: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i);
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h >>> 0;
}

const round = (n: number) => Math.round(n);
const range = (mid: number, half: number, currency: string): MoneyRange => ({
  low: round(mid * (1 - half)),
  high: round(mid * (1 + half)),
  currency,
});

function monthsOfUse(s: ListingSubmission, now: Date): number | undefined {
  if (typeof s.usageMonths === "number") return s.usageMonths;
  const m = s.purchaseDate?.match(/^(\d{4})-(\d{2})/);
  if (!m) return undefined;
  const months = (now.getUTCFullYear() - Number(m[1])) * 12 + (now.getUTCMonth() + 1 - Number(m[2]));
  return Math.max(0, months);
}

function severityOf(text: string): DetectedDefect["severity"] {
  if (/broken|cracked|dead|not work|doesn'?t work|missing|leak/i.test(text)) return "major";
  if (/scratch|dent|worn|scuff|crease|flak|stain|mark|shiny|crush/i.test(text)) return "cosmetic";
  return "minor";
}

const DEFECT_PENALTY = { cosmetic: 0.03, minor: 0.05, major: 0.18 } as const;

/**
 * Deterministic valuation with no network and no API key. Same submission, same result.
 * Magic words (demo and tests only): "[needs-info]" in the title or description gives needs_more_info,
 * "[reject]" gives rejected. The real provider lives in services/verifier and replaces this behind
 * createValuationProvider().
 */
export class MockValuationProvider implements ValuationProvider {
  constructor(private readonly now: () => Date = () => new Date()) {}

  async valuate(s: ListingSubmission, opts?: { signal?: AbortSignal }): Promise<ValuationResult> {
    opts?.signal?.throwIfAborted();
    const now = this.now();
    const createdAt = now.toISOString();
    const text = `${s.title} ${s.description}`;
    const base = { detectedDefects: [] as DetectedDefect[], mismatches: [] as string[], model: "mock", createdAt };

    if (/\[reject\]/i.test(text)) {
      return { ...base, status: "rejected", confidence: "high", reasoning: "Mock rejection requested by marker.", rejectionReason: "This item cannot be listed on SWAP (mock rule)." };
    }
    const hasVideo = s.media.some((m) => m.kind === "video" || m.kind === "video_frame");
    if (/\[needs-info\]/i.test(text) || s.media.length === 0 || s.title.trim().length < 3) {
      const questions: string[] = [];
      if (s.media.length === 0) questions.push("Add at least one clear photo of the item.");
      if (!hasVideo) questions.push("Add a detailed video that shows all sides and any defects.");
      if (!s.brand || !s.model) questions.push("Which brand and model is it?");
      if (questions.length === 0) questions.push("Can you describe the item and its condition in more detail?");
      return { ...base, status: "needs_more_info", confidence: "low", reasoning: "Not enough information to estimate a value.", questionsForSeller: questions };
    }

    const currency = s.purchasePrice?.currency ?? "EUR";
    const jitter = 0.7 + (fnv1a(`${s.brand ?? ""}|${s.model ?? ""}|${s.title}`) % 1000) / 1000; // 0.7 .. 1.7
    const anchor = (BASE_NEW_PRICE[s.category.toLowerCase()] ?? BASE_NEW_PRICE.other!) * jitter;
    const paid = s.purchasePrice?.amount;
    const newMid = paid ?? anchor;

    const months = monthsOfUse(s, now);
    const ageFactor = months === undefined ? 0.65 : Math.max(0.2, Math.exp(-0.02 * months));

    const detected: DetectedDefect[] = s.declaredDefects.map((d) => ({
      description: d.description,
      source: "text",
      severity: severityOf(d.description),
    }));
    const penalty = Math.min(0.4, detected.reduce((sum, d) => sum + DEFECT_PENALTY[d.severity], 0));
    const mid = newMid * ageFactor * (1 - penalty);

    const confidence: ValuationResult["confidence"] =
      s.brand && s.model && paid !== undefined && hasVideo ? "high" : (s.brand && s.model) || paid !== undefined ? "medium" : "low";
    // Mock outputs are illustrative only; never present them as high-confidence evidence.
    const safeConfidence = confidence === "high" ? "medium" : confidence;
    const half = RANGE_HALF_WIDTH[safeConfidence];

    const usage = months === undefined ? "unknown usage time" : `${months} months of use`;
    const description = [
      s.title.trim() + ".",
      s.brand || s.model ? `${[s.brand, s.model].filter(Boolean).join(" ")}.` : "",
      `${usage[0]!.toUpperCase()}${usage.slice(1)}.`,
      s.declaredDefects.length ? `Known issues: ${s.declaredDefects.map((d) => d.description.trim().replace(/\.$/, "")).join("; ")}.` : "No defects declared.",
    ]
      .filter(Boolean)
      .join(" ");

    return {
      status: "ok",
      identifiedProduct: s.brand || s.model ? { brand: s.brand, model: s.model, confidence: s.brand && s.model ? "medium" : "low" } : undefined,
      currentNewPrice: {
        ...range(newMid, 0.1, currency),
        sources: [{ title: "Mock price table (no web search was performed)", url: `mock://price-table/${s.category}`, retrievedAt: createdAt }],
      },
      estimatedPurchasePrice: paid === undefined ? range(newMid, 0.15, currency) : undefined,
      estimatedValue: range(mid, half, currency),
      confidence: safeConfidence,
      reasoning: `Mock estimate: ${paid === undefined ? "category price anchor" : "your stated purchase price"}, adjusted for ${usage} and ${detected.length} declared defect(s). This is an estimate, not a guarantee.`,
      detectedDefects: detected,
      mismatches: [],
      suggestedDescription: description,
      model: "mock",
      createdAt,
    };
  }
}
