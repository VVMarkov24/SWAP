import type { DetectedDefect, ListingSubmission, PriceSource, ValuationProvider, ValuationResult } from "@swap/contracts";
import { BudgetExceededError, DailyLedger, ValuationBudget, type CallRecord } from "./budget.ts";
import { ResultCache, canonicalJson, sha256 } from "./cache.ts";
import { mapCategory } from "./categories.ts";
import type { VerifierConfig } from "./config.ts";
import { convert, currencyForMarket, roundPrice } from "./currency.ts";
import { VerifierUnavailableError, type LlmClient } from "./llm.ts";
import { hashId, stderrLogger, type Logger } from "./log.ts";
import { MediaError, dedupeImages, prepareImage, selectMedia, type PreparedImage } from "./media.ts";
import { runPolishPass } from "./passes/polish.ts";
import { runPricePass, type PriceResult } from "./passes/prices.ts";
import { runVisionPass } from "./passes/vision.ts";
import { PROMPT_VERSION } from "./prompts.ts";
import { baseResult, declaredDefects, mergeDefects, reasoningText, rejectionText } from "./result.ts";
import { cleanIdentifier, cleanModelText, hardBlockReason, looksLikeInjection } from "./safety.ts";
import { ageInMonths, minConfidence, valuate, type Confidence } from "./valuation.ts";
import { extractVideoFrames, VideoDecoderUnavailableError, type VideoFrameExtractor } from "./video.ts";

export type RunMeta = {
  listingId: string;
  status: ValuationResult["status"];
  cacheHit: boolean;
  costUsd: number;
  exposureUsd: number;
  calls: CallRecord[];
  durationMs: number;
  /** Price offers the grounding filter dropped, with reasons (for debugging, contains URLs: keep out of public logs). */
  rejectedOffers: { url: string; reason: string }[];
  polishCheck?: string;
};

export type PipelineDeps = {
  config: VerifierConfig;
  llm: LlmClient;
  now?: () => Date;
  logger?: Logger;
  ledger?: DailyLedger;
  cache?: ResultCache<ValuationResult>;
  extractVideoFrames?: VideoFrameExtractor;
  /** Called once per valuation with cost and call records, so the API can persist spend. */
  onRunComplete?: (meta: RunMeta) => void;
};

type Ctx = {
  s: ListingSubmission;
  now: Date;
  budget: ValuationBudget;
  signal: AbortSignal;
  transientSkip: boolean;
  rejectedOffers: RunMeta["rejectedOffers"];
  polishCheck?: string;
  bypassCache: boolean;
};

export class ClaudeValuationProvider implements ValuationProvider {
  readonly kind = "claude" as const;
  private readonly cfg: VerifierConfig;
  private readonly now: () => Date;
  private readonly log: Logger;
  private readonly ledger: DailyLedger;
  private readonly cache: ResultCache<ValuationResult>;

  constructor(private readonly deps: PipelineDeps) {
    this.cfg = deps.config;
    this.now = deps.now ?? (() => new Date());
    this.log = deps.logger ?? stderrLogger;
    this.ledger = deps.ledger ?? new DailyLedger(this.now);
    this.cache = deps.cache ?? new ResultCache<ValuationResult>(this.cfg.cacheTtlSeconds * 1000, 500, () => this.now().getTime());
  }

  async valuate(s: ListingSubmission, opts?: { signal?: AbortSignal; bypassCache?: boolean }): Promise<ValuationResult> {
    const started = Date.now();
    const now = this.now();
    const deadline = AbortSignal.timeout(this.cfg.timeouts.deadlineMs);
    const signal = opts?.signal ? AbortSignal.any([opts.signal, deadline]) : deadline;
    const budget = new ValuationBudget(
      this.cfg.budget.perValuationUsd,
      s.ownerId,
      this.ledger,
      this.cfg.budget.perOwnerPerDayUsd,
      this.cfg.budget.globalPerDayUsd,
    );
    const ctx: Ctx = { s, now, budget, signal, transientSkip: false, rejectedOffers: [], bypassCache: opts?.bypassCache ?? false };
    let cacheHit = false;
    let result: ValuationResult;
    try {
      const r = await this.run(ctx);
      cacheHit = r.cacheHit;
      result = r.result;
    } catch (err) {
      this.finish(ctx, "error", started, false);
      if (opts?.signal?.aborted) throw opts.signal.reason ?? err;
      if (deadline.aborted) throw new VerifierUnavailableError("valuation deadline exceeded", err);
      throw err;
    }
    this.finish(ctx, result.status, started, cacheHit);
    return result;
  }

  private finish(ctx: Ctx, status: string, started: number, cacheHit: boolean): void {
    const exposure = ctx.budget.calls.filter((c) => c.exposure).reduce((n, c) => n + c.usd, 0);
    const meta: RunMeta = {
      listingId: ctx.s.listingId,
      status: status as RunMeta["status"],
      cacheHit,
      costUsd: ctx.budget.spentUsd - exposure,
      exposureUsd: exposure,
      calls: ctx.budget.calls,
      durationMs: Date.now() - started,
      rejectedOffers: ctx.rejectedOffers,
      polishCheck: ctx.polishCheck,
    };
    this.log("valuation", {
      listing: hashId(ctx.s.listingId),
      owner: hashId(ctx.s.ownerId),
      status,
      cacheHit,
      costUsd: Number(meta.costUsd.toFixed(5)),
      exposureUsd: Number(exposure.toFixed(5)),
      calls: ctx.budget.calls.length,
      searches: ctx.budget.calls.reduce((n, c) => n + c.searches, 0),
      rejectedOffers: ctx.rejectedOffers.length,
      durationMs: meta.durationMs,
    });
    this.deps.onRunComplete?.(meta);
  }

  private async run(ctx: Ctx): Promise<{ result: ValuationResult; cacheHit: boolean }> {
    const { s, now } = ctx;
    const cfg = this.cfg;
    const base = baseResult(cfg.models.vision, now, s);
    const needsInfo = (questions: string[], reasoning: string, extra: Partial<ValuationResult> = {}): ValuationResult => ({
      ...base,
      status: "needs_more_info",
      confidence: "low",
      reasoning,
      questionsForSeller: questions,
      ...extra,
    });

    if (cfg.disabled) {
      return {
        result: { ...needsInfo([], "An estimate is unavailable because automatic checks are switched off. Try again later or edit the listing."), model: "disabled" },
        cacheHit: false,
      };
    }

    // Deterministic pre-checks: no paid call for these.
    const allText = [s.title, s.description, s.brand, s.model, ...s.declaredDefects.map((d) => d.description)].filter(Boolean).join("\n");
    const blocked = hardBlockReason(allText);
    if (blocked) {
      return {
        result: { ...base, status: "rejected", confidence: "high", reasoning: `Listings of ${blocked} are not allowed on SWAP.`, rejectionReason: `Listings of ${blocked} are not allowed on SWAP.` },
        cacheHit: false,
      };
    }
    const sel = selectMedia(s.media, cfg.media);
    const extracted: PreparedImage[] = [];
    const decodedVideos = new Set<string>();
    let usedClientFrames = false;
    for (const video of s.media.filter((asset) => asset.kind === "video")) {
      try {
        const remaining = cfg.media.maxFrames - extracted.length;
        if (remaining <= 0) break;
        const frames = await (this.deps.extractVideoFrames ?? extractVideoFrames)(video, { ...cfg.media, maxFrames: remaining }, ctx.signal);
        if (!frames.length) throw new MediaError(video.id, "unreadable");
        extracted.push(...frames);
        decodedVideos.add(video.id);
      } catch (error) {
        if (error instanceof VideoDecoderUnavailableError && sel.frames.some((frame) => frame.sourceVideoId === video.id)) {
          usedClientFrames = true;
          continue;
        }
        if (!(error instanceof MediaError) && !(error instanceof VideoDecoderUnavailableError)) throw error;
        return {
          result: needsInfo(
            [`We couldn't read this video. Upload a new MP4, MOV or WebM up to ${cfg.media.maxVideoSeconds} seconds long. Include linked still frames if your app supports them.`],
            "The video could not be decoded for checking.",
          ),
          cacheHit: false,
        };
      }
    }
    const clientFrames = sel.frames.filter((frame) => !decodedVideos.has(frame.sourceVideoId ?? "")).slice(0, cfg.media.maxFrames - extracted.length);
    if (!sel.photos.length && !clientFrames.length && !extracted.length) {
      return { result: needsInfo(["Please add at least one clear photo of the item."], "There are no photos to check."), cacheHit: false };
    }

    const images: PreparedImage[] = [...extracted];
    let unreadable = 0;
    for (const settled of await Promise.allSettled([...sel.photos, ...clientFrames].map((a) => prepareImage(a, cfg.media, ctx.signal)))) {
      if (settled.status === "fulfilled") images.push(settled.value);
      else if (settled.reason instanceof MediaError) unreadable++;
      else throw settled.reason;
    }
    if (unreadable) this.log("media_unreadable", { listing: hashId(s.listingId), count: unreadable });
    const unique = dedupeImages(images);
    if (!unique.length) {
      return {
        result: needsInfo(["We couldn't open your photos. Please upload them again as JPEG or PNG."], "None of the photos could be read."),
        cacheHit: false,
      };
    }

    const market = (s.marketCountry ?? cfg.defaultMarket).toUpperCase();
    const cacheKey = sha256(
      canonicalJson({
        v: PROMPT_VERSION,
        models: cfg.models,
        effort: cfg.effort,
        polish: cfg.polish,
        usedClientFrames,
        market,
        // the whole submission (including ownerId) is in the key, so a cached result never crosses tenants
        s: { ...s, media: s.media.map((m) => ({ ...m, uri: undefined })) },
        images: unique.map((i) => i.sha256),
      }),
    );
    const cached = ctx.bypassCache ? undefined : this.cache.get(cacheKey);
    if (cached) return { result: cached, cacheHit: true };

    const result = await this.analyse(ctx, unique, market, base, needsInfo);
    if (usedClientFrames) result.reasoning += " Video checking used still frames supplied by the app because the server video decoder was unavailable.";
    if (!ctx.transientSkip && !ctx.bypassCache) this.cache.set(cacheKey, result);
    return { result, cacheHit: false };
  }

  private async analyse(
    ctx: Ctx,
    images: PreparedImage[],
    market: string,
    base: ReturnType<typeof baseResult>,
    needsInfo: (q: string[], r: string, extra?: Partial<ValuationResult>) => ValuationResult,
  ): Promise<ValuationResult> {
    const { s, now, budget, signal } = ctx;
    const cfg = this.cfg;
    const llm = this.deps.llm;

    // (a) vision
    let vision;
    try {
      vision = await runVisionPass(llm, budget, cfg, s, images, signal);
    } catch (err) {
      if (err instanceof BudgetExceededError) {
        ctx.transientSkip = true;
        return needsInfo(
          [err.scope === "owner" ? "You've reached today's limit for automatic checks. Please try again tomorrow." : "Please try again in a little while."],
          "The automatic check could not run because its spending limit was reached.",
        );
      }
      throw err;
    }
    if (vision.kind === "refusal") {
      return needsInfo(
        ["We couldn't check this listing automatically. Please make sure the photos show only the item you are offering."],
        "We couldn't estimate this listing from these photos. Try again later or edit the listing and resubmit.",
      );
    }
    if (vision.kind === "invalid") {
      return needsInfo(["Please retake the photos in good light and add the brand and model."], "The automatic check could not produce a usable result.");
    }
    const v = vision.output;
    const kindOf = new Map(images.map((i) => [i.id, i.kind]));
    const originalMediaIds = new Map(images.map((image) => [
      image.id,
      image.sourceVideoId && image.id.startsWith(`${image.sourceVideoId}:frame:`) ? image.sourceVideoId : image.id,
    ]));

    if (v.safety.verdict === "prohibited" || v.safety.verdict === "unsafe" || v.safety.verdict === "non_physical") {
      const reason = rejectionText(v.safety.kind, v.safety.verdict);
      return { ...base, status: "rejected", confidence: "medium", reasoning: reason, rejectionReason: reason };
    }

    const visible: DetectedDefect[] = v.visibleDefects.map((d) => ({
      description: d.description,
      source: d.mediaId && kindOf.get(d.mediaId) === "video_frame" ? "video" : "photo",
      severity: d.severity,
      ...(d.mediaId ? { mediaId: originalMediaIds.get(d.mediaId) ?? d.mediaId } : {}),
    }));
    const defects = mergeDefects(visible, declaredDefects(s));
    const mismatches = v.contradictions.map((c) => `You wrote "${c.sellerClaim}", but ${c.observed}${c.mediaId ? ` (image ${c.mediaId})` : ""}.`);
    const modelQuestions = v.questionsForSeller;

    if (!v.mediaQuality.usable) {
      return needsInfo(
        modelQuestions.length ? modelQuestions : ["Please add sharper, well-lit photos that show the whole item and any label or model number."],
        `The photos are not clear enough to check the item${v.mediaQuality.issues.length ? ` (${v.mediaQuality.issues.join("; ")})` : ""}.`,
        { detectedDefects: defects, mismatches },
      );
    }
    if (v.mediaMatchesDescription === "no") {
      return needsInfo(
        ["The photos seem to show a different item than the description. Please check the photos or update the title and description."],
        "The photos and the description don't seem to show the same item, so no value was estimated.",
        { detectedDefects: defects, mismatches: [...mismatches, v.itemMismatchReason ?? "The photos show a different item than described."] },
      );
    }

    // Identity: the model's if it is reasonably sure, else the seller's own brand/model at low confidence.
    const vBrand = cleanIdentifier(v.identification.brand);
    const vModel = cleanIdentifier(v.identification.model);
    let identity: { brand?: string; model?: string; productName: string; confidence: Confidence } | undefined;
    if (v.identification.confidence !== "low" && vModel) {
      identity = {
        brand: vBrand,
        model: vModel,
        productName: cleanIdentifier(v.identification.productName) ?? [vBrand, vModel].filter(Boolean).join(" "),
        confidence: v.mediaMatchesDescription === "unclear" ? minConfidence(v.identification.confidence, "medium") : v.identification.confidence,
      };
    } else {
      const sBrand = cleanIdentifier(s.brand);
      const sModel = cleanIdentifier(s.model);
      if (sModel) identity = { brand: sBrand, model: sModel, productName: [sBrand, sModel].filter(Boolean).join(" "), confidence: "low" };
    }
    if (!identity) {
      return needsInfo(
        modelQuestions.length ? modelQuestions : ["What is the exact brand and model? A photo of the label or model number helps."],
        "We couldn't identify the exact product, so no price could be looked up.",
        { detectedDefects: defects, mismatches, identifiedProduct: { brand: vBrand, model: vModel, confidence: "low" } },
      );
    }

    const category = v.identification.category !== "other" ? v.identification.category : mapCategory(`${s.category} ${s.title}`);
    const currency = currencyForMarket(market);

    // (b) web price
    let prices: PriceResult | undefined;
    let priceNote: string | undefined;
    try {
      prices = await runPricePass(llm, budget, cfg, { productName: identity.productName, brand: identity.brand, model: identity.model, market, currency }, signal, this.now);
      ctx.rejectedOffers = prices.rejected;
      if (prices.failure === "incomplete" || prices.failure === "tool_error") ctx.transientSkip = true;
      if (!prices.offers.length) priceNote = "No reliable current price for this exact product was found online.";
    } catch (err) {
      if (signal.aborted) throw err;
      if (!(err instanceof BudgetExceededError) && !(err instanceof VerifierUnavailableError)) throw err;
      ctx.transientSkip = true;
      priceNote = "The online price search could not run this time.";
    }

    const offers = prices?.offers ?? [];
    const newPrice = offers.length
      ? {
          low: Math.min(...offers.map((o) => o.amount)),
          high: Math.max(...offers.map((o) => o.amount)),
          sourceCount: offers.length,
          domainCount: new Set(offers.map((o) => o.domain)).size,
        }
      : undefined;

    const extra: string[] = [];
    const declared = s.purchasePrice ? convert(s.purchasePrice.amount, s.purchasePrice.currency, currency) : undefined;
    if (s.purchasePrice && declared === undefined) extra.push(`The purchase price currency (${cleanModelText(s.purchasePrice.currency, 8)}) could not be converted, so it was not used.`);
    if (declared !== undefined && newPrice && declared > newPrice.high * 1.5 && !(prices?.launchPrice && declared <= prices.launchPrice * 1.2)) {
      mismatches.push(
        `The purchase price you entered (${roundPrice(declared)} ${currency}) is well above the current new price (${roundPrice(newPrice.low)} to ${roundPrice(newPrice.high)} ${currency}).`,
      );
    }

    const injection =
      v.sellerTextContainsInstructions || [s.title, s.description, s.brand, s.model, ...s.declaredDefects.map((d) => d.description)].some(looksLikeInjection);
    if (injection) extra.push("Parts of the description looked like instructions to the AI; they were ignored.");
    const conditionContradiction = v.contradictions.some((c) => c.kind === "condition");

    const age = ageInMonths(s.purchaseDate, s.usageMonths, now);
    if (s.purchaseDate && age === undefined && s.usageMonths === undefined) extra.push("The purchase date could not be read, so the age was assumed.");

    const val = valuate({
      category,
      currency,
      newPrice,
      declaredPurchase: declared,
      launchPrice: prices?.launchPrice,
      ageMonths: age,
      grade: v.conditionGrade,
      defects,
      identificationConfidence: identity.confidence,
      capAtMedium: injection || conditionContradiction || v.safety.verdict === "uncertain",
    });

    const identifiedProduct = { brand: identity.brand, model: identity.model, confidence: identity.confidence };
    const currentNewPrice = newPrice
      ? {
          low: roundPrice(newPrice.low),
          high: roundPrice(newPrice.high),
          currency,
          sources: offers.map(
            (o): PriceSource => ({ title: o.title, url: o.url, price: { amount: o.originalAmount, currency: o.originalCurrency }, retrievedAt: o.retrievedAt }),
          ),
        }
      : undefined;
    const product = [identity.brand, identity.model].filter(Boolean).join(" ") || identity.productName;

    if (!val) {
      return needsInfo(
        ["We couldn't find a reliable current price for this exact product online. What did you pay for it, and when did you buy it?"],
        reasoningText({ product, identConfidence: identity.confidence, priceNote, defectCount: defects.length, extra }),
        { identifiedProduct, detectedDefects: defects, mismatches },
      );
    }

    const reasoning = reasoningText({
      product,
      identConfidence: identity.confidence,
      newPrice: currentNewPrice ? { ...currentNewPrice, sources: offers.length } : undefined,
      priceNote,
      val,
      grade: v.conditionGrade,
      defectCount: defects.length,
      category,
      extra,
    });
    const result: ValuationResult = {
      ...base,
      status: conditionContradiction ? "needs_more_info" : "ok",
      identifiedProduct,
      ...(currentNewPrice ? { currentNewPrice } : {}),
      ...(val.estimatedPurchasePrice && !s.purchasePrice ? { estimatedPurchasePrice: val.estimatedPurchasePrice } : {}),
      estimatedValue: val.estimatedValue,
      confidence: val.confidence,
      reasoning,
      detectedDefects: defects,
      mismatches,
    };
    if (conditionContradiction) {
      result.questionsForSeller = [
        "Some of what the description says doesn't match the photos (see the differences listed). Please update the description or add clearer photos.",
      ];
      return result;
    }

    // (d) optional polish, only for listings that are otherwise ready
    if (cfg.polish) {
      try {
        const p = await runPolishPass(llm, budget, cfg, s, visible.map((d) => d.description), [identity.brand ?? "", identity.model ?? "", identity.productName], signal);
        ctx.polishCheck = p.check ? (p.check.ok ? "ok" : p.check.reason) : "no_output";
        if (p.text) result.suggestedDescription = p.text;
      } catch (err) {
        if (signal.aborted) throw err;
        if (!(err instanceof BudgetExceededError) && !(err instanceof VerifierUnavailableError)) throw err;
        ctx.polishCheck = "skipped";
      }
    }
    return result;
  }
}
