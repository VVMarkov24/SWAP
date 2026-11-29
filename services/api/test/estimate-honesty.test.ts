import type { ValuationResult } from "@swap/contracts";
import { describe, expect, it } from "vitest";
import { iso, newId } from "../src/context";
import { estimateOf, estimateStatuses } from "../src/services/listing-views";
import { makeCtx, publish, trader } from "./helpers/fixtures";

const result = (model: string, sources: string[] = [], confidence: ValuationResult["confidence"] = "medium"): ValuationResult => ({
  status: "ok",
  currentNewPrice: sources.length ? {
    low: 100, high: 120, currency: "EUR",
    sources: sources.map((url) => ({ title: "Price reference", url, retrievedAt: "2026-11-29T00:00:00.000Z" })),
  } : undefined,
  estimatedValue: { low: 70, high: 90, currency: "EUR" },
  confidence,
  reasoning: "Fixture result.",
  detectedDefects: [],
  mismatches: [],
  model,
  createdAt: "2026-11-29T00:00:00.000Z",
});

describe("estimate attribution", () => {
  it("labels grounded sources, seller-declared prices, mock estimates and legacy estimates honestly", async () => {
    const ctx = await makeCtx();
    try {
      const owner = await trader(ctx, "Owner");
      const cases = [
        { title: "Grounded", result: result("fixture", ["https://shop.example/a", "https://shop.example/b"]) },
        { title: "Seller price", result: result("fixture"), purchasePrice: 120 },
        { title: "Mock", result: result("mock", ["mock://price-table/tech"], "high") },
      ];
      for (const entry of cases) {
        const id = await publish(ctx, owner.trader.id, entry.title, [70, 90]);
        const valuationId = newId();
        await ctx.db.insertInto("valuations").values({
          id: valuationId, listing_id: id, listing_version: 1, status: "ok",
          result_json: JSON.stringify(entry.result), created_at: iso(ctx),
        }).execute();
        await ctx.db.updateTable("listings").set({
          current_valuation_id: valuationId,
          ...(entry.purchasePrice ? { purchase_price_amount: entry.purchasePrice, purchase_price_currency: "EUR" } : {}),
        }).where("id", "=", id).execute();
        const row = await ctx.db.selectFrom("listings").selectAll().where("id", "=", id).executeTakeFirstOrThrow();
        const info = (await estimateStatuses(ctx, [row])).get(id)!;
        const shown = estimateOf(row, info)!;
        if (entry.title === "Grounded") expect(shown).toMatchObject({ basis: "shop_prices", sourceCount: 2 });
        if (entry.title === "Seller price") expect(shown).toMatchObject({ basis: "seller_price" });
        if (entry.title === "Mock") expect(shown).toMatchObject({ basis: "mock", confidence: "medium" });
      }

      const legacyId = await publish(ctx, owner.trader.id, "Legacy", [70, 90]);
      await ctx.db.updateTable("listings").set({ value_confidence: "high" }).where("id", "=", legacyId).execute();
      const legacyRow = await ctx.db.selectFrom("listings").selectAll().where("id", "=", legacyId).executeTakeFirstOrThrow();
      expect(estimateOf(legacyRow)).toMatchObject({ basis: "unknown", confidence: "medium", note: expect.not.stringContaining("AI estimate") });
    } finally {
      await ctx.db.destroy();
    }
  });
});
