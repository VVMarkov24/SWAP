import { hiddenFrom, requireActive } from "./trust-policy";
import type { Money, ValuationResult } from "@swap/contracts";
import type { AppContext } from "../context";
import { iso, newId, withTx } from "../context";
import type { EstimateReviewJobsTable, ValuationReportsTable } from "../db/types";
import { conflict, notFound, unprocessable } from "../errors";
import { buildSubmission } from "../jobs/valuation";
import { assessEstimateReport } from "../valuation/estimate-review";
import { parseValuationResult } from "../valuation/schema";
import { getListing } from "./listings";

const n = (r: { numUpdatedRows: bigint } | undefined): number => Number(r?.numUpdatedRows ?? 0n);

export type ValuationReportInput = { reason: string; suggestedAmount?: number };

export type ValuationReportView = {
  id: string;
  listingId: string;
  title: string;
  listingVersion: number;
  valuationId: string;
  reporterId: string;
  reason: string;
  suggestedEstimate?: Money;
  status: ValuationReportsTable["status"];
  outcome: ValuationReportsTable["outcome"];
  rationale: string | null;
  createdAt: string;
  assessedAt: string | null;
};

function reportView(row: ValuationReportsTable, title: string): ValuationReportView {
  return {
    id: row.id,
    listingId: row.listing_id,
    title,
    listingVersion: row.listing_version,
    valuationId: row.valuation_id,
    reporterId: row.reporter_id,
    reason: row.reason,
    ...(row.suggested_amount !== null && row.suggested_currency
      ? { suggestedEstimate: { amount: row.suggested_amount, currency: row.suggested_currency } }
      : {}),
    status: row.status,
    outcome: row.outcome,
    rationale: row.rationale,
    createdAt: row.created_at,
    assessedAt: row.assessed_at,
  };
}

/** Creates one private allegation per reporter/current estimate and coalesces the fresh appraisal job. */
export async function createValuationReport(
  ctx: AppContext,
  listingId: string,
  reporterId: string,
  input: ValuationReportInput,
): Promise<{ id: string; status: ValuationReportsTable["status"] }> {
  const listing = await getListing(ctx, listingId);
  if (!listing || await hiddenFrom(ctx.db, reporterId, listing.owner_id, listingId) || (listing.status !== "published" && listing.status !== "reserved")) throw notFound("Published listing");
  if (!listing.current_valuation_id) throw conflict("estimate_unavailable", "This listing has no current approved estimate.");
  const valuation = await ctx.db.selectFrom("valuations").selectAll().where("id", "=", listing.current_valuation_id).executeTakeFirst();
  if (!valuation || valuation.listing_version !== listing.version || valuation.status !== "ok") {
    throw conflict("estimate_unavailable", "This listing has no current approved estimate.");
  }
  const current = parseValuationResult(JSON.parse(valuation.result_json) as unknown);
  if (current.status !== "ok" || !current.estimatedValue) throw conflict("estimate_unavailable", "This listing has no current approved estimate.");
  const estimateCurrency = current.estimatedValue.currency;

  const result = await withTx(ctx, async ({ trx }) => {
    const id = newId();
    // The insert is the transaction's first write. SQLite's unique key makes retries idempotent.
    await trx.updateTable("traders").set({ id: reporterId }).where("id", "=", reporterId).execute();
    await requireActive(trx, reporterId);
    const inserted = await trx
      .insertInto("valuation_reports")
      .values({
        id,
        listing_id: listingId,
        listing_version: listing.version,
        valuation_id: valuation.id,
        reporter_id: reporterId,
        reason: input.reason,
        suggested_amount: input.suggestedAmount ?? null,
        suggested_currency: input.suggestedAmount === undefined ? null : estimateCurrency,
        status: "queued",
        outcome: null,
        rationale: null,
        created_at: iso(ctx),
        assessed_at: null,
      })
      .onConflict((oc) => oc.columns(["listing_id", "valuation_id", "reporter_id"]).doNothing())
      .executeTakeFirst();

    const sameEstimate = await trx
      .updateTable("listings")
      .set((eb) => ({ updated_at: eb.ref("updated_at") }))
      .where("id", "=", listingId)
      .where("version", "=", listing.version)
      .where("current_valuation_id", "=", valuation.id)
      .where("status", "in", ["published", "reserved"])
      .executeTakeFirst();
    if (n(sameEstimate) === 0) throw conflict("estimate_changed", "The listing changed while the report was submitted. Reload and try again.");

    const row = Number(inserted.numInsertedOrUpdatedRows ?? 0n) > 0
      ? { id, status: "queued" as const }
      : await trx
          .selectFrom("valuation_reports")
          .select(["id", "status"])
          .where("listing_id", "=", listingId)
          .where("valuation_id", "=", valuation.id)
          .where("reporter_id", "=", reporterId)
          .executeTakeFirstOrThrow();
    await trx
      .insertInto("estimate_review_jobs")
      .values({
        id: newId(), listing_id: listingId, listing_version: listing.version, valuation_id: valuation.id,
        status: "queued", attempts: 0, run_after: iso(ctx), last_error: null, fresh_result_json: null,
        review_outcome: null, review_rationale: null, created_at: iso(ctx), updated_at: iso(ctx),
      })
      .onConflict((oc) => oc.columns(["listing_id", "valuation_id"]).doNothing())
      .execute();
    return { id: row.id, status: row.status };
  });
  const job = await ctx.db.selectFrom("estimate_review_jobs").selectAll().where("listing_id", "=", listingId).where("valuation_id", "=", valuation.id).executeTakeFirstOrThrow();
  const report = await ctx.db.selectFrom("valuation_reports").selectAll().where("id", "=", result.id).executeTakeFirstOrThrow();
  if (job.status === "done" && report.status === "queued") {
    const fresh = job.fresh_result_json ? parseValuationResult(JSON.parse(job.fresh_result_json) as unknown) : undefined;
    const assessment = fresh
      ? assessEstimateReport({ current, fresh, ...(report.suggested_amount !== null && report.suggested_currency ? { reportedEstimate: { amount: report.suggested_amount, currency: report.suggested_currency } } : {}) })
      : { outcome: "inconclusive" as const, rationale: job.review_rationale ?? "The shared fresh appraisal was inconclusive." };
    await finalizeReports(ctx, job, [{ id: report.id, ...assessment }], job.fresh_result_json);
  }
  const final = await ctx.db.selectFrom("valuation_reports").select(["id", "status"]).where("id", "=", result.id).executeTakeFirstOrThrow();
  return { id: final.id, status: final.status };
}

export async function listValuationReports(
  ctx: AppContext,
  q: { status?: ValuationReportsTable["status"]; limit: number },
): Promise<ValuationReportView[]> {
  let query = ctx.db
    .selectFrom("valuation_reports as r")
    .innerJoin("listings as l", "l.id", "r.listing_id")
    .selectAll("r")
    .select("l.title")
    .orderBy("r.created_at", "desc")
    .limit(q.limit);
  if (q.status) query = query.where("r.status", "=", q.status);
  return (await query.execute()).map((r) => reportView(r, r.title));
}

type ReviewJob = EstimateReviewJobsTable;

async function finalizeReports(
  ctx: AppContext,
  job: ReviewJob,
  assessments: { id: string; outcome: "plausible" | "not_supported" | "inconclusive"; rationale: string }[],
  freshResultJson: string | null,
): Promise<void> {
  await withTx(ctx, async ({ trx, notify }) => {
    const now = iso(ctx);
    // First write both takes SQLite's write lock and verifies the original approved snapshot is still live.
    const stillCurrent = n(await trx.updateTable("listings")
      .set((eb) => ({ updated_at: eb.ref("updated_at") }))
      .where("id", "=", job.listing_id)
      .where("version", "=", job.listing_version)
      .where("current_valuation_id", "=", job.valuation_id)
      .where("status", "in", ["published", "reserved"])
      .executeTakeFirst());
    // Include any report committed while the provider was running. New reports cannot race past this
    // transaction: SQLite's write lock is already held and they will see the job as done afterward.
    const pending = await trx.selectFrom("valuation_reports").selectAll()
      .where("listing_id", "=", job.listing_id).where("valuation_id", "=", job.valuation_id)
      .where("status", "=", "queued").execute();
    const assessmentById = new Map(assessments.map((item) => [item.id, item]));
    const storedFresh = freshResultJson ? parseValuationResult(JSON.parse(freshResultJson) as unknown) : undefined;
    let current: ValuationResult | undefined;
    if (storedFresh && stillCurrent) {
      const valuation = await trx.selectFrom("valuations").select("result_json").where("id", "=", job.valuation_id).executeTakeFirst();
      if (valuation) current = parseValuationResult(JSON.parse(valuation.result_json) as unknown);
    }
    const allAssessments = pending.map((report) => {
      const requested = assessmentById.get(report.id);
      if (requested) return requested;
      if (current && storedFresh) return {
        id: report.id,
        ...assessEstimateReport({
          current,
          fresh: storedFresh,
          ...(report.suggested_amount !== null && report.suggested_currency
            ? { reportedEstimate: { amount: report.suggested_amount, currency: report.suggested_currency } }
            : {}),
        }),
      };
      return { id: report.id, outcome: "inconclusive" as const, rationale: "The fresh appraisal did not produce a reusable comparison." };
    });
    const changedReports: { id: string; outcome: string; rationale: string }[] = [];
    for (const item of allAssessments) {
      const outcome = stillCurrent ? item.outcome : "inconclusive";
      const rationale = stillCurrent ? item.rationale : "The listing changed while the fresh appraisal was running; no comparison was applied to the changed listing.";
      const updated = n(await trx.updateTable("valuation_reports")
        .set({ status: outcome === "inconclusive" ? "inconclusive" : "assessed", outcome, rationale: rationale.slice(0, 1000), assessed_at: now })
        .where("id", "=", item.id).where("status", "=", "queued").executeTakeFirst());
      if (updated) changedReports.push({ id: item.id, outcome, rationale });
    }
    const summary = changedReports[0];
    await trx.updateTable("estimate_review_jobs").set({
      status: "done", last_error: null, fresh_result_json: freshResultJson,
      review_outcome: summary?.outcome as ReviewJob["review_outcome"] ?? null,
      review_rationale: summary?.rationale.slice(0, 1000) ?? null,
      updated_at: now,
    }).where("id", "=", job.id).execute();
    if (!ctx.config.adminTraderIds.length) return;
    const validAdmins = await trx.selectFrom("traders").select("id").where("id", "in", ctx.config.adminTraderIds).execute();
    const reportMap = new Map(pending.map((report) => [report.id, report]));
    for (const item of changedReports) {
      const report = reportMap.get(item.id);
      if (!report) continue;
      for (const { id: adminId } of validAdmins) {
        await notify(adminId, "valuation_report_reviewed", {
          listingId: report.listing_id,
          reportId: report.id,
          outcome: item.outcome,
          message: `A listing estimate report was assessed: ${item.outcome.replaceAll("_", " ")}. ${item.rationale.slice(0, 180)}`,
        });
      }
    }
  });
}

async function finishInconclusive(ctx: AppContext, job: ReviewJob, reason: string): Promise<void> {
  const ids = await ctx.db.selectFrom("valuation_reports").select("id").where("listing_id", "=", job.listing_id).where("valuation_id", "=", job.valuation_id).where("status", "=", "queued").execute();
  await finalizeReports(ctx, job, ids.map((r) => ({ id: r.id, outcome: "inconclusive" as const, rationale: reason })), null);
}

async function runReview(ctx: AppContext, job: ReviewJob): Promise<void> {
  const now = iso(ctx);
  const claim = n(await ctx.db.updateTable("estimate_review_jobs")
    .set((eb) => ({ status: "running", attempts: eb("attempts", "+", 1), updated_at: now }))
    .where("id", "=", job.id).where("status", "=", "queued").executeTakeFirst());
  if (!claim) return;
  const attempts = job.attempts + 1;
  const listing = await getListing(ctx, job.listing_id);
  const valuation = listing?.current_valuation_id === job.valuation_id
    ? await ctx.db.selectFrom("valuations").selectAll().where("id", "=", job.valuation_id).executeTakeFirst()
    : undefined;
  if (!listing || (listing.status !== "published" && listing.status !== "reserved") || listing.version !== job.listing_version || !valuation || valuation.listing_version !== job.listing_version || valuation.status !== "ok") {
    await finishInconclusive(ctx, job, "The listing or approved estimate changed before review; no fresh comparison was made.");
    return;
  }
  let fresh: ValuationResult;
  try {
    const controller = new AbortController();
    let timer: NodeJS.Timeout | undefined;
    const timeout = new Promise<never>((_, reject) => {
      timer = setTimeout(() => { controller.abort(); reject(new Error(`valuation review timed out after ${ctx.config.valuation.timeoutMs} ms`)); }, ctx.config.valuation.timeoutMs);
    });
    try {
      fresh = parseValuationResult(await Promise.race([
        ctx.provider.valuate({
          ...await buildSubmission(ctx, listing),
          // Use a dedicated daily budget bucket so public reports cannot consume the listing owner's quota.
          ownerId: "__swap_estimate_review__",
        }, { signal: controller.signal, bypassCache: true }),
        timeout,
      ]));
    } finally { clearTimeout(timer); }
  } catch (error) {
    const message = (error instanceof Error ? error.message : String(error)).slice(0, 500);
    if (attempts < ctx.config.valuation.maxAttempts) {
      const delay = ctx.config.valuation.backoffMs * 2 ** (attempts - 1);
      await ctx.db.updateTable("estimate_review_jobs").set({
        status: "queued", last_error: message, run_after: new Date(ctx.clock().getTime() + delay).toISOString(), updated_at: iso(ctx),
      }).where("id", "=", job.id).execute();
      return;
    }
    await finishInconclusive(ctx, job, `Fresh appraisal failed after ${attempts} attempts: ${message}`);
    return;
  }
  const current = parseValuationResult(JSON.parse(valuation.result_json) as unknown);
  const reports = await ctx.db.selectFrom("valuation_reports").selectAll().where("listing_id", "=", job.listing_id).where("valuation_id", "=", job.valuation_id).where("status", "=", "queued").execute();
  const assessments = reports.map((report) => ({
    id: report.id,
    ...assessEstimateReport({
      current,
      fresh,
      ...(report.suggested_amount !== null && report.suggested_currency
        ? { reportedEstimate: { amount: report.suggested_amount, currency: report.suggested_currency } }
        : {}),
    }),
  }));
  await finalizeReports(ctx, job, assessments, JSON.stringify(fresh));
}

async function recoverStaleReviews(ctx: AppContext): Promise<void> {
  const cutoff = new Date(ctx.clock().getTime() - (ctx.config.valuation.timeoutMs + 30_000)).toISOString();
  await ctx.db.updateTable("estimate_review_jobs").set({ status: "queued", updated_at: iso(ctx) })
    .where("status", "=", "running").where("updated_at", "<", cutoff).execute();
}

export async function processDueEstimateReviews(ctx: AppContext): Promise<number> {
  await recoverStaleReviews(ctx);
  const jobs = await ctx.db.selectFrom("estimate_review_jobs").selectAll().where("status", "=", "queued")
    .where("run_after", "<=", iso(ctx)).orderBy("run_after").orderBy("id").limit(25).execute();
  const queue = [...jobs];
  const worker = async () => { for (let j = queue.shift(); j; j = queue.shift()) await runReview(ctx, j); };
  await Promise.all(Array.from({ length: Math.min(ctx.config.valuation.concurrency, queue.length) }, worker));
  return jobs.length;
}
