import type { ValuationProvider, ValuationResult } from "@swap/contracts";
import { describe, expect, it, vi } from "vitest";
import { buildApp } from "../src/http/app";
import { iso, newId } from "../src/context";
import { processDueEstimateReviews } from "../src/services/valuation-reports";
import { makeCtx, publish, trader } from "./helpers/fixtures";

const valuation = (range: { low: number; high: number }, createdAt: string): ValuationResult => ({
  status: "ok",
  identifiedProduct: { brand: "Acme", model: "X1", confidence: "medium" },
  currentNewPrice: { low: 300, high: 320, currency: "EUR", sources: [{ title: "Acme store", url: "https://shop.example/item", price: { amount: 310, currency: "EUR" }, retrievedAt: createdAt }] },
  estimatedValue: { ...range, currency: "EUR" },
  confidence: "medium",
  reasoning: "Grounded fixture estimate.",
  detectedDefects: [], mismatches: [], model: "fixture-verifier", createdAt,
});

describe("estimate reports", () => {
  it("deduplicates per trader and estimate, rechecks once without allegation text, alerts admins, and never edits the listing", async () => {
    const ctx = await makeCtx();
    const owner = await trader(ctx, "Owner");
    const reporter = await trader(ctx, "Reporter");
    const secondReporter = await trader(ctx, "Second reporter");
    const racingReporter = await trader(ctx, "Racing reporter");
    const lateReporter = await trader(ctx, "Late reporter");
    const admin = await trader(ctx, "Admin");
    ctx.config.adminTraderIds.push(admin.trader.id);
    ctx.config.adminApiKey = "test-only-moderation-service-key-00000";
    const listingId = await publish(ctx, owner.trader.id, "Acme X1 headphones", [100, 120]);
    const currentAt = iso(ctx);
    const current = valuation({ low: 100, high: 120 }, currentAt);
    const valuationId = newId();
    await ctx.db.insertInto("valuations").values({ id: valuationId, listing_id: listingId, listing_version: 1, status: "ok", result_json: JSON.stringify(current), created_at: currentAt }).execute();
    await ctx.db.updateTable("listings").set({ current_valuation_id: valuationId, value_low: 100, value_high: 120, value_currency: "EUR", value_confidence: "medium" }).where("id", "=", listingId).execute();

    const fresh = valuation({ low: 200, high: 240 }, new Date(Date.now() + 1_000).toISOString());
    let releaseFresh!: () => void;
    const freshGate = new Promise<void>((resolve) => { releaseFresh = resolve; });
    const valuate = vi.fn<ValuationProvider["valuate"]>(async () => { await freshGate; return fresh; });
    ctx.provider = { valuate };
    const app = await buildApp(ctx);
    const headers = (token: string) => ({ authorization: `Bearer ${token}` });
    try {
      expect((await app.inject({ method: "POST", url: `/listings/${listingId}/valuation-reports`, payload: { reason: "Current displayed value seems too low.", suggestedAmount: 220 } })).statusCode).toBe(401);
      const create = () => app.inject({ method: "POST", url: `/listings/${listingId}/valuation-reports`, headers: headers(reporter.token), payload: { reason: "Current displayed value seems too low.", suggestedAmount: 220 } });
      const first = await create();
      expect(first.statusCode).toBe(202);
      const created = first.json();
      const duplicate = await app.inject({ method: "POST", url: `/listings/${listingId}/valuation-reports`, headers: headers(reporter.token), payload: { reason: "A second reason that must not replace the first.", suggestedAmount: 220 } });
      expect(duplicate.statusCode).toBe(202);
      expect(duplicate.json().id).toBe(created.id);
      const second = await app.inject({ method: "POST", url: `/listings/${listingId}/valuation-reports`, headers: headers(secondReporter.token), payload: { reason: "My own evidence suggests another amount.", suggestedAmount: 110 } });
      expect(second.statusCode).toBe(202);
      expect(await ctx.db.selectFrom("valuation_reports").select("id").execute()).toHaveLength(2);
      expect(await ctx.db.selectFrom("estimate_review_jobs").select("id").execute()).toHaveLength(1);

      const review = processDueEstimateReviews(ctx);
      await vi.waitFor(() => expect(valuate).toHaveBeenCalledTimes(1));
      const racing = await app.inject({ method: "POST", url: `/listings/${listingId}/valuation-reports`, headers: headers(racingReporter.token), payload: { reason: "This arrived while the verifier was still checking.", suggestedAmount: 220 } });
      expect(racing.statusCode).toBe(202);
      expect(racing.json().status).toBe("queued");
      releaseFresh();
      expect(await review).toBe(1);
      expect(valuate).toHaveBeenCalledTimes(1);
      expect(valuate.mock.calls[0]![1]).toEqual(expect.objectContaining({ bypassCache: true }));
      expect(valuate.mock.calls[0]![0].ownerId).toBe("__swap_estimate_review__");
      expect(valuate.mock.calls[0]![0].ownerId).not.toBe(owner.trader.id);
      expect(JSON.stringify(valuate.mock.calls[0]![0])).not.toContain("Current displayed value seems too low");
      const report = await ctx.db.selectFrom("valuation_reports").selectAll().where("id", "=", created.id).executeTakeFirstOrThrow();
      expect(report).toMatchObject({ status: "assessed", outcome: "plausible", reason: "Current displayed value seems too low." });
      const secondReport = await ctx.db.selectFrom("valuation_reports").selectAll().where("id", "=", second.json().id).executeTakeFirstOrThrow();
      expect(secondReport).toMatchObject({ status: "inconclusive", outcome: "inconclusive", suggested_amount: 110 });
      const racingReport = await ctx.db.selectFrom("valuation_reports").selectAll().where("id", "=", racing.json().id).executeTakeFirstOrThrow();
      expect(racingReport).toMatchObject({ status: "assessed", outcome: "plausible" });
      const updatedListing = await ctx.db.selectFrom("listings").selectAll().where("id", "=", listingId).executeTakeFirstOrThrow();
      expect(updatedListing).toMatchObject({ status: "published", current_valuation_id: valuationId, value_low: 100, value_high: 120 });

      const denied = await app.inject({ method: "GET", url: "/admin/valuation-reports", headers: headers(reporter.token) });
      expect(denied.statusCode).toBe(401);
      const adminView = await app.inject({ method: "GET", url: "/admin/valuation-reports", headers: headers(ctx.config.adminApiKey!) });
      expect(adminView.statusCode).toBe(200);
      expect(adminView.json().items.find((item: { id: string }) => item.id === created.id)).toMatchObject({ reporterId: reporter.trader.id, reason: "Current displayed value seems too low.", outcome: "plausible" });
      const notifications = await ctx.db.selectFrom("notifications").selectAll().where("trader_id", "=", admin.trader.id).execute();
      expect(notifications).toHaveLength(3);
      expect(notifications.every((item) => item.type === "valuation_report_reviewed")).toBe(true);
      expect(notifications.map((item) => item.payload).join(" ")).toContain('"outcome":"plausible"');
      expect(notifications.map((item) => item.payload).join(" ")).toContain('"outcome":"inconclusive"');
      expect(notifications.map((item) => item.payload).join(" ")).not.toContain("Current displayed value seems too low");

      const late = await app.inject({ method: "POST", url: `/listings/${listingId}/valuation-reports`, headers: headers(lateReporter.token), payload: { reason: "I have another comparison for this listing.", suggestedAmount: 220 } });
      expect(late.statusCode).toBe(202);
      expect(late.json().status).toBe("assessed");
      expect(valuate).toHaveBeenCalledTimes(1);
      const adminItems = (await app.inject({ method: "GET", url: "/admin/valuation-reports", headers: headers(ctx.config.adminApiKey!) })).json().items;
      expect(adminItems.find((item: { id: string }) => item.id === created.id)).toMatchObject({ reporterId: reporter.trader.id, reason: "Current displayed value seems too low.", outcome: "plausible" });
      expect(adminItems.find((item: { id: string }) => item.id === late.json().id)).toMatchObject({ outcome: "plausible", status: "assessed" });
      expect(await ctx.db.selectFrom("notifications").select("id").where("trader_id", "=", admin.trader.id).execute()).toHaveLength(4);
    } finally {
      await app.close();
      await ctx.db.destroy();
    }
  });

  it("makes a changed listing snapshot inconclusive without spending on a fresh valuation", async () => {
    const ctx = await makeCtx();
    const owner = await trader(ctx, "Owner");
    const reporter = await trader(ctx, "Reporter");
    const admin = await trader(ctx, "Admin");
    ctx.config.adminTraderIds.push(admin.trader.id);
    ctx.config.adminApiKey = "test-only-moderation-service-key-00000";
    const listingId = await publish(ctx, owner.trader.id, "Acme X1 headphones", [100, 120]);
    const currentAt = iso(ctx);
    const current = valuation({ low: 100, high: 120 }, currentAt);
    const valuationId = newId();
    await ctx.db.insertInto("valuations").values({ id: valuationId, listing_id: listingId, listing_version: 1, status: "ok", result_json: JSON.stringify(current), created_at: currentAt }).execute();
    await ctx.db.updateTable("listings").set({ current_valuation_id: valuationId }).where("id", "=", listingId).execute();
    const valuate = vi.fn<ValuationProvider["valuate"]>();
    ctx.provider = { valuate };
    const app = await buildApp(ctx);
    try {
      const response = await app.inject({ method: "POST", url: `/listings/${listingId}/valuation-reports`, headers: { authorization: `Bearer ${reporter.token}` }, payload: { reason: "The visible estimate needs another look." } });
      expect(response.statusCode).toBe(202);
      await ctx.db.updateTable("listings").set({ version: 2 }).where("id", "=", listingId).execute();
      await processDueEstimateReviews(ctx);
      expect(valuate).not.toHaveBeenCalled();
      const report = await ctx.db.selectFrom("valuation_reports").selectAll().executeTakeFirstOrThrow();
      expect(report).toMatchObject({ status: "inconclusive", outcome: "inconclusive" });
      expect((await ctx.db.selectFrom("notifications").selectAll().where("trader_id", "=", admin.trader.id).execute())).toHaveLength(1);
    } finally {
      await app.close();
      await ctx.db.destroy();
    }
  });
});
