import type { ListingSubmission, ValuationProvider, ValuationResult } from "@swap/contracts";
import { mapCategory } from "./categories.ts";
import { convert, currencyForMarket } from "./currency.ts";
import { baseResult, declaredDefects, reasoningText } from "./result.ts";
import { hardBlockReason, looksLikeInjection } from "./safety.ts";
import { selectMedia } from "./media.ts";
import { ageInMonths, valuate } from "./valuation.ts";

/**
 * Deterministic stand-in used when no API key is configured (local dev, CI, the API's own tests).
 * No network, no model: it reuses the same rules and valuation function on the seller's own fields,
 * and says plainly that no AI was used. It never invents a market price.
 */
export class MockValuationProvider implements ValuationProvider {
  readonly kind = "mock" as const;
  constructor(private readonly opts: { defaultMarket?: string; now?: () => Date } = {}) {}

  async valuate(s: ListingSubmission, opts?: { signal?: AbortSignal }): Promise<ValuationResult> {
    opts?.signal?.throwIfAborted();
    const now = (this.opts.now ?? (() => new Date()))();
    const base = { ...baseResult("mock", now, s) };
    const prefix = "[Mock check, no AI was used.]";
    const text = [s.title, s.description, s.brand, s.model, ...s.declaredDefects.map((d) => d.description)].filter(Boolean).join("\n");

    const blocked = hardBlockReason(text);
    if (blocked) {
      const reason = `Listings of ${blocked} are not allowed on SWAP.`;
      return { ...base, status: "rejected", confidence: "high", reasoning: `${prefix} ${reason}`, rejectionReason: reason };
    }
    const sel = selectMedia(s.media, { maxPhotos: 8, maxFrames: 6, maxFramesPerVideo: 4 });
    if (sel.videosWithoutFrames.length) {
      return {
        ...base,
        status: "needs_more_info",
        confidence: "low",
        reasoning: `${prefix} The video arrived without extracted frames.`,
        questionsForSeller: ["Please upload the video again from the app so it can send still frames from it, or add a few photos instead."],
      };
    }
    if (!sel.photos.length && !sel.frames.length) {
      return { ...base, status: "needs_more_info", confidence: "low", reasoning: `${prefix} There are no photos to check.`, questionsForSeller: ["Please add at least one clear photo of the item."] };
    }
    if (!s.brand || !s.model) {
      return {
        ...base,
        status: "needs_more_info",
        confidence: "low",
        reasoning: `${prefix} Brand and model are needed.`,
        questionsForSeller: ["What is the exact brand and model?"],
      };
    }
    const currency = currencyForMarket(s.marketCountry ?? this.opts.defaultMarket ?? "BG");
    const declared = s.purchasePrice ? convert(s.purchasePrice.amount, s.purchasePrice.currency, currency) : undefined;
    const defects = declaredDefects(s);
    const val = valuate({
      category: mapCategory(`${s.category} ${s.title}`),
      currency,
      declaredPurchase: declared,
      ageMonths: ageInMonths(s.purchaseDate, s.usageMonths, now),
      grade: defects.length ? "good" : "like_new",
      defects,
      identificationConfidence: "low",
      capAtMedium: looksLikeInjection(text),
    });
    const identifiedProduct = { brand: s.brand, model: s.model, confidence: "low" as const };
    if (!val) {
      return {
        ...base,
        status: "needs_more_info",
        confidence: "low",
        identifiedProduct,
        reasoning: `${prefix} The mock has no web search, so it needs the purchase price.`,
        questionsForSeller: ["What did you pay for it, and when did you buy it?"],
      };
    }
    return {
      ...base,
      status: "ok",
      identifiedProduct,
      estimatedValue: val.estimatedValue,
      confidence: "low",
      reasoning: `${prefix} ${reasoningText({ product: `${s.brand} ${s.model}`, identConfidence: "low", val, grade: defects.length ? "good" : "like_new", defectCount: defects.length })}`,
    };
  }
}
