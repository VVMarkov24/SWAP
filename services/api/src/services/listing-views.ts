import type { DeclaredDefect, MoneyRange, ValuationResult } from "@swap/contracts";
import type { AppContext } from "../context";
import type { ListingsTable, MediaTable } from "../db/types";
import { getTraders, toPublicTrader, type TraderPublic } from "./traders";

export type ListingRow = ListingsTable;

export const ESTIMATE_NOTE =
  "Estimated value in the item's current condition. This range is not a price, guarantee or saving.";

export type EstimateBasis = "shop_prices" | "seller_price" | "mock" | "unknown";
export type EstimateInfo = { status: EstimateStatus; basis: EstimateBasis; sourceCount?: number };

function estimateBasis(result: ValuationResult, row: ListingRow): Pick<EstimateInfo, "basis" | "sourceCount"> {
  if (result.model === "mock") return { basis: "mock" };
  const sourceCount = result.currentNewPrice?.sources.filter((source) => /^https:\/\//i.test(source.url)).length ?? 0;
  if (sourceCount > 0) return { basis: "shop_prices", sourceCount };
  if (row.purchase_price_amount !== null) return { basis: "seller_price" };
  // Older successful results may not retain enough structured evidence to label their basis safely.
  return { basis: "unknown" };
}

function displayConfidence(result: ValuationResult, basis?: EstimateBasis): ValuationResult["confidence"] {
  return result.confidence === "high" && (result.model === "mock" || basis !== "shop_prices") ? "medium" : result.confidence;
}

function attributedRange<T extends MoneyRange & { confidence?: string | null }>(range: T | null | undefined, info?: EstimateInfo) {
  return range ? {
    ...range,
    ...(info ? { basis: info.basis, sourceCount: info.sourceCount } : { basis: "unknown" as const }),
    ...(info?.basis !== "shop_prices" && range.confidence === "high" ? { confidence: "medium" } : {}),
  } : null;
}

export const estimateOf = (r: ListingRow, info?: EstimateInfo) =>
  r.value_low === null || r.value_high === null || r.value_currency === null
    ? null
    : attributedRange({
        low: r.value_low,
        high: r.value_high,
        currency: r.value_currency,
        confidence: r.value_confidence,
        isEstimate: true as const,
        note: ESTIMATE_NOTE,
      }, info);

export const mediaView = (m: MediaTable) => ({
  id: m.id,
  kind: m.kind,
  mimeType: m.mime_type,
  sizeBytes: m.size_bytes,
  url: `/media/${m.id}`,
  sourceVideoId: m.source_video_id ?? undefined,
  atSeconds: m.at_seconds ?? undefined,
});

export const parseDefects = (r: ListingRow): DeclaredDefect[] => JSON.parse(r.declared_defects) as DeclaredDefect[];

export async function loadMedia(ctx: AppContext, listingIds: string[]): Promise<Map<string, MediaTable[]>> {
  const out = new Map<string, MediaTable[]>();
  if (listingIds.length === 0) return out;
  const rows = await ctx.db
    .selectFrom("media")
    .selectAll()
    .where("listing_id", "in", listingIds)
    .orderBy("created_at")
    .orderBy("id")
    .execute();
  for (const m of rows) (out.get(m.listing_id) ?? out.set(m.listing_id, []).get(m.listing_id)!).push(m);
  return out;
}

/** Latest valuation for the listing's current version, or null if it was edited since. */
export async function currentValuation(ctx: AppContext, r: ListingRow): Promise<ValuationResult | null> {
  if (!r.current_valuation_id) return null;
  const v = await ctx.db.selectFrom("valuations").selectAll().where("id", "=", r.current_valuation_id).executeTakeFirst();
  if (!v || v.listing_version !== r.version) return null;
  return JSON.parse(v.result_json) as ValuationResult;
}

export type EstimateStatus = "pending" | "ready" | "unavailable";

/** Resolve public estimate state in batches so marketplace pages do not issue one query per card. */
export async function estimateStatuses(ctx: AppContext, rows: ListingRow[]): Promise<Map<string, EstimateInfo>> {
  const result = new Map<string, EstimateInfo>();
  if (rows.length === 0) return result;
  const valuationIds = rows.flatMap((r) => r.current_valuation_id ? [r.current_valuation_id] : []);
  const [valuations, jobs] = await Promise.all([
    valuationIds.length ? ctx.db.selectFrom("valuations").selectAll().where("id", "in", valuationIds).execute() : Promise.resolve([]),
    ctx.db.selectFrom("valuation_jobs").selectAll().where("listing_id", "in", rows.map((r) => r.id)).execute(),
  ]);
  const valuationById = new Map(valuations.map((v) => [v.id, v]));
  for (const row of rows) {
    const valuation = row.current_valuation_id ? valuationById.get(row.current_valuation_id) : undefined;
    if (valuation && valuation.listing_version === row.version) {
      const parsed = JSON.parse(valuation.result_json) as ValuationResult;
      if (parsed.status === "ok" && parsed.estimatedValue) result.set(row.id, { status: "ready", ...estimateBasis(parsed, row) });
      else result.set(row.id, { status: "unavailable", basis: "unknown" });
      continue;
    }
    if (row.value_low !== null && row.value_high !== null && row.value_currency !== null) {
      result.set(row.id, { status: "ready", basis: "unknown" });
      continue;
    }
    const job = jobs.filter((j) => j.listing_id === row.id && j.listing_version === row.version)
      .sort((a, b) => b.created_at.localeCompare(a.created_at))[0];
    result.set(row.id, { status: job?.status === "failed" || job?.status === "done" ? "unavailable" : "pending", basis: "unknown" });
  }
  return result;
}

/** What other traders may see of a published listing. No purchase price, no valuation reasoning or sources. */
export function publicView(r: ListingRow, owner: TraderPublic, media: MediaTable[], estimateInfo: EstimateInfo = { status: "pending", basis: "unknown" }) {
  return {
    id: r.id,
    owner,
    status: r.status,
    title: r.title,
    category: r.category,
    description: r.published_description ?? r.description,
    brand: r.brand ?? undefined,
    model: r.model ?? undefined,
    usageMonths: r.usage_months ?? undefined,
    declaredDefects: parseDefects(r),
    estimatedValue: estimateOf(r, estimateInfo),
    estimateStatus: estimateInfo.status,
    media: media.map(mediaView),
    publishedAt: r.published_at ?? undefined,
  };
}

/** Everything about the owner's own listing, including private fields and the full valuation. */
export async function ownerView(ctx: AppContext, r: ListingRow) {
  const [media, valuation, owner, wants, statuses] = await Promise.all([
    loadMedia(ctx, [r.id]),
    currentValuation(ctx, r),
    getTraders(ctx, [r.owner_id]),
    ctx.db.selectFrom("listing_wants").select("liked_listing_id").where("listing_id", "=", r.id).orderBy("rank").execute(),
    estimateStatuses(ctx, [r]),
  ]);
  return {
    ...publicView(r, toPublicTrader(owner.get(r.owner_id)!), media.get(r.id) ?? [], statuses.get(r.id)),
    description: r.description,
    publishedDescription: r.published_description ?? undefined,
    purchasePrice: r.purchase_price_amount === null ? undefined : { amount: r.purchase_price_amount, currency: r.purchase_price_currency },
    purchaseDate: r.purchase_date ?? undefined,
    locale: r.locale ?? undefined,
    marketCountry: r.market_country ?? undefined,
    version: r.version,
    createdAt: r.created_at,
    updatedAt: r.updated_at,
    submittedAt: r.submitted_at ?? undefined,
    wants: { likes: wants.map((w) => w.liked_listing_id), request: r.want_text },
    /** Present once the AI has looked at the current version of the listing. */
    valuation: valuation
      ? {
          status: valuation.status,
          isEstimate: true as const,
          note: ESTIMATE_NOTE,
          estimatedValue: attributedRange(valuation.estimatedValue ? { ...valuation.estimatedValue, confidence: displayConfidence(valuation, statuses.get(r.id)?.basis) } : undefined, statuses.get(r.id)),
          confidence: displayConfidence(valuation, statuses.get(r.id)?.basis),
          identifiedProduct: valuation.identifiedProduct,
          currentNewPrice: valuation.currentNewPrice,
          estimatedPurchasePrice: valuation.estimatedPurchasePrice,
          reasoning: valuation.reasoning,
          detectedDefects: valuation.detectedDefects,
          mismatches: valuation.mismatches,
          suggestedDescription: valuation.suggestedDescription,
          questionsForSeller: valuation.questionsForSeller,
          rejectionReason: valuation.rejectionReason,
          model: valuation.model,
          createdAt: valuation.createdAt,
        }
      : null,
  };
}

/** Compact listing card used inside offers and lists. */
export type ListingSummary = {
  id: string;
  ownerId: string;
  title: string;
  category: string;
  brand?: string;
  model?: string;
  estimatedValue: ReturnType<typeof estimateOf>;
  photoUrl: string | null;
};

export async function loadSummaries(ctx: AppContext, ids: string[]): Promise<Map<string, ListingSummary>> {
  const out = new Map<string, ListingSummary>();
  if (ids.length === 0) return out;
  const uniq = [...new Set(ids)];
  const [rows, media] = await Promise.all([
    ctx.db.selectFrom("listings").selectAll().where("id", "in", uniq).execute(),
    loadMedia(ctx, uniq),
  ]);
  const infos = await estimateStatuses(ctx, rows);
  for (const r of rows) {
    const photo = (media.get(r.id) ?? []).find((m) => m.kind === "photo");
    out.set(r.id, {
      id: r.id,
      ownerId: r.owner_id,
      title: r.title,
      category: r.category,
      brand: r.brand ?? undefined,
      model: r.model ?? undefined,
      estimatedValue: estimateOf(r, infos.get(r.id)),
      photoUrl: photo ? `/media/${photo.id}` : null,
    });
  }
  return out;
}
