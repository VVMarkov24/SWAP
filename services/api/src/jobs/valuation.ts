import { resolve } from "node:path";
import type { ListingSubmission, MediaAsset, ValuationResult } from "@swap/contracts";
import type { AppContext } from "../context";
import { iso, withTx } from "../context";
import type { ValuationJobsTable } from "../db/types";
import { parseDefects, type ListingRow } from "../services/listing-views";
import { parseValuationResult } from "../valuation/schema";
import { newId } from "../context";
import { cancelOpenOffersTouching } from "../services/offers";
import { refreshMarketplace } from "../services/matching";

const n = (r: { numUpdatedRows: bigint } | undefined): number => Number(r?.numUpdatedRows ?? 0n);
type Job = ValuationJobsTable;

/** Maps a listing row plus its media to the contract the provider consumes. */
export async function buildSubmission(ctx: AppContext, r: ListingRow): Promise<ListingSubmission> {
  const media = await ctx.db.selectFrom("media").selectAll().where("listing_id", "=", r.id).orderBy("created_at").orderBy("id").execute();
  const assets: MediaAsset[] = media.map((m) => ({
    id: m.id,
    kind: m.kind,
    mimeType: m.mime_type,
    uri: resolve(ctx.config.uploadDir, m.path),
    ...(m.source_video_id ? { sourceVideoId: m.source_video_id } : {}),
    ...(m.at_seconds !== null ? { atSeconds: m.at_seconds } : {}),
  }));
  return {
    listingId: r.id,
    ownerId: r.owner_id,
    title: r.title,
    category: r.category,
    description: r.description,
    ...(r.brand ? { brand: r.brand } : {}),
    ...(r.model ? { model: r.model } : {}),
    ...(r.purchase_price_amount !== null && r.purchase_price_currency
      ? { purchasePrice: { amount: r.purchase_price_amount, currency: r.purchase_price_currency } }
      : {}),
    ...(r.purchase_date ? { purchaseDate: r.purchase_date } : {}),
    ...(r.usage_months !== null ? { usageMonths: r.usage_months } : {}),
    declaredDefects: parseDefects(r),
    media: assets,
    ...(r.locale ? { locale: r.locale } : {}),
    ...(r.market_country ? { marketCountry: r.market_country } : {}),
  };
}

async function callProvider(ctx: AppContext, submission: ListingSubmission): Promise<ValuationResult> {
  const ac = new AbortController();
  let timer: NodeJS.Timeout | undefined;
  const timeout = new Promise<never>((_, reject) => {
    timer = setTimeout(() => {
      ac.abort();
      reject(new Error(`valuation timed out after ${ctx.config.valuation.timeoutMs} ms`));
    }, ctx.config.valuation.timeoutMs);
  });
  try {
    const raw = await Promise.race([ctx.provider.valuate(submission, { signal: ac.signal }), timeout]);
    return parseValuationResult(raw);
  } finally {
    clearTimeout(timer);
  }
}

/** Jobs left `running` by a crash are put back in the queue once they are clearly stale. */
async function recoverStale(ctx: AppContext): Promise<void> {
  const cutoff = new Date(ctx.clock().getTime() - (ctx.config.valuation.timeoutMs + 30_000)).toISOString();
  await ctx.db
    .updateTable("valuation_jobs")
    .set({ status: "queued", updated_at: iso(ctx) })
    .where("status", "=", "running")
    .where("updated_at", "<", cutoff)
    .execute();
}

async function runJob(ctx: AppContext, job: Job): Promise<void> {
  const now = iso(ctx);
  // Claim: only one worker flips queued -> running.
  const claimed = n(
    await ctx.db
      .updateTable("valuation_jobs")
      .set((eb) => ({ status: "running" as const, attempts: eb("attempts", "+", 1), updated_at: now }))
      .where("id", "=", job.id)
      .where("status", "=", "queued")
      .executeTakeFirst(),
  );
  if (claimed === 0) return;
  const attempts = job.attempts + 1;
  const finish = (status: "done" | "failed", error: string | null = null) =>
    ctx.db.updateTable("valuation_jobs").set({ status, last_error: error, updated_at: iso(ctx) }).where("id", "=", job.id).execute();

  // Legacy submissions transition through valuating. Instant-published listings keep their
  // public status while the estimate runs, but only at the version that created this job.
  const moved = n(
    await ctx.db
      .updateTable("listings")
      .set({ status: "valuating", updated_at: now })
      .where("id", "=", job.listing_id)
      .where("version", "=", job.listing_version)
      .where("status", "in", ["submitted", "valuating"])
      .executeTakeFirst(),
  );
  const listing = await ctx.db.selectFrom("listings").selectAll().where("id", "=", job.listing_id).executeTakeFirst();
  const alreadyPublished = (listing?.status === "published" || listing?.status === "reserved") && listing.version === job.listing_version;
  if ((moved === 0 && !alreadyPublished) || !listing) {
    await finish("done", "superseded");
    return;
  }

  let result: ValuationResult;
  try {
    result = await callProvider(ctx, await buildSubmission(ctx, listing));
  } catch (err) {
    const message = (err instanceof Error ? err.message : String(err)).slice(0, 500);
    if (attempts < ctx.config.valuation.maxAttempts) {
      const delay = ctx.config.valuation.backoffMs * 2 ** (attempts - 1);
      await ctx.db
        .updateTable("valuation_jobs")
        .set({ status: "queued", last_error: message, run_after: new Date(ctx.clock().getTime() + delay).toISOString(), updated_at: iso(ctx) })
        .where("id", "=", job.id)
        .execute();
      return;
    }
    await failListing(ctx, job, message);
    return;
  }

  await withTx(ctx, async ({ trx, notify }) => {
    const isPublished = listing.status === "published" || listing.status === "reserved";
    const isReserved = listing.status === "reserved";
    const next = result.status === "ok" ? "awaiting_owner_approval" : result.status === "rejected" ? "rejected" : "needs_more_info";
    const valuationId = newId();
    // CAS on version and status: a stale or withdrawn listing discards the result.
    const moved2 = n(
      await trx
        .updateTable("listings")
        .set({
          ...(!isPublished || (result.status === "rejected" && !isReserved) ? { status: next } : {}),
          current_valuation_id: valuationId,
          ...(isPublished && result.status === "ok" && result.estimatedValue ? {
            value_low: result.estimatedValue.low,
            value_high: result.estimatedValue.high,
            value_currency: result.estimatedValue.currency,
            value_confidence: result.confidence,
          } : {}),
          updated_at: iso(ctx),
        })
        .where("id", "=", job.listing_id)
        .where("version", "=", job.listing_version)
        .where("status", "in", isPublished ? ["published", "reserved"] : ["valuating"])
        .executeTakeFirst(),
    );
    await trx
      .updateTable("valuation_jobs")
      .set({ status: "done", last_error: moved2 === 0 ? "superseded" : null, updated_at: iso(ctx) })
      .where("id", "=", job.id)
      .execute();
    if (moved2 === 0) return;
    await trx
      .insertInto("valuations")
      .values({
        id: valuationId,
        listing_id: job.listing_id,
        listing_version: job.listing_version,
        status: result.status,
        result_json: JSON.stringify(result),
        created_at: iso(ctx),
      })
      .execute();
    if (result.status === "ok") {
      await notify(listing.owner_id, "valuation_ready", {
        listingId: listing.id,
        isEstimate: true,
        estimatedValue: result.estimatedValue,
        confidence: result.confidence,
        hasSuggestedDescription: Boolean(result.suggestedDescription),
      });
    } else if (result.status === "needs_more_info" && !isPublished) {
      await notify(listing.owner_id, "needs_more_info", { listingId: listing.id, questions: result.questionsForSeller ?? [] });
    } else if (result.status === "rejected" && !isPublished) {
      await notify(listing.owner_id, "listing_rejected", { listingId: listing.id, reason: result.rejectionReason ?? null });
    } else if (result.status === "rejected") {
      const reason = result.rejectionReason ?? "This listing does not meet SWAP's safety requirements.";
      if (!isReserved) {
        await cancelOpenOffersTouching({ trx, notify }, ctx, { listingIds: [listing.id] }, reason);
      }
      await notify(listing.owner_id, "listing_rejected", { listingId: listing.id, reason });
    } else if (result.status === "needs_more_info") {
      await notify(listing.owner_id, "valuation_failed", { listingId: listing.id, message: "The listing is still published, but we could not estimate it yet." });
    }
  });
  if (listing.status === "published" || listing.status === "reserved") await refreshMarketplace(ctx);
}

/** Retries are exhausted: legacy submissions return to draft; instant-published listings stay available. */
async function failListing(ctx: AppContext, job: Job, message: string): Promise<void> {
  let shouldRefreshMarketplace = false;
  await withTx(ctx, async ({ trx, notify }) => {
    await trx.updateTable("valuation_jobs").set({ status: "failed", last_error: message, updated_at: iso(ctx) }).where("id", "=", job.id).execute();
    const r = await trx
      .updateTable("listings")
      .set((eb) => ({ status: "draft" as const, version: eb("version", "+", 1), updated_at: iso(ctx) }))
      .where("id", "=", job.listing_id)
      .where("version", "=", job.listing_version)
      .where("status", "=", "valuating")
      .executeTakeFirst();
    if (n(r) === 0) {
      const published = await trx.selectFrom("listings").select("owner_id").where("id", "=", job.listing_id)
        .where("version", "=", job.listing_version).where("status", "in", ["published", "reserved"]).executeTakeFirst();
      if (!published) return;
      shouldRefreshMarketplace = true;
      await notify(published.owner_id, "valuation_failed", { listingId: job.listing_id, message: "The listing is still published, but we could not estimate it right now." });
      return;
    }
    const l = await trx.selectFrom("listings").select("owner_id").where("id", "=", job.listing_id).executeTakeFirstOrThrow();
    await notify(l.owner_id, "valuation_failed", { listingId: job.listing_id, message: "We could not estimate this item right now. Please submit it again." });
  });
  if (shouldRefreshMarketplace) await refreshMarketplace(ctx);
}

/** Processes every due job once (concurrency-limited). Returns how many were attempted. */
export async function processDueJobs(ctx: AppContext): Promise<number> {
  await recoverStale(ctx);
  const due = await ctx.db
    .selectFrom("valuation_jobs")
    .selectAll()
    .where("status", "=", "queued")
    .where("run_after", "<=", iso(ctx))
    .orderBy("run_after")
    .orderBy("id")
    .limit(50)
    .execute();
  const queue = [...due];
  const worker = async () => {
    for (let j = queue.shift(); j; j = queue.shift()) await runJob(ctx, j);
  };
  await Promise.all(Array.from({ length: Math.min(ctx.config.valuation.concurrency, queue.length) }, worker));
  return due.length;
}

/** Test and seed helper: keeps processing until nothing is due (retry backoff counts as not due). */
export async function drainJobs(ctx: AppContext, maxRounds = 20): Promise<void> {
  for (let i = 0; i < maxRounds; i++) if ((await processDueJobs(ctx)) === 0) return;
}
