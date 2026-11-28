import { describe, expect, it } from "vitest";
import { verifyOffers, type Evidence } from "../src/grounding.ts";
import type { PriceReport } from "../src/schemas.ts";

const url = "https://shop.example/headphones";
const evidence: Evidence = new Map([
  ["shop.example/headphones", { texts: ["Sony WH-1000XM4 headphones. Price: 349,00 €."] }],
]);
const offer = (over: Partial<PriceReport["offers"][number]> = {}): PriceReport["offers"][number] => ({
  url,
  sellerName: "shop.example",
  productTitle: "Sony WH-1000XM5",
  price: 349,
  currency: "EUR",
  condition: "new",
  quote: "Sony WH-1000XM4 headphones. Price: 349,00 €.",
  ...over,
});
const report = (offers: PriceReport["offers"], launchPrice: PriceReport["launchPrice"] = null): PriceReport => ({ offers, launchPrice });
const ctx = { model: "WH-1000XM5", targetCurrency: "EUR", fallbackRetrievedAt: "2026-11-28T10:00:00Z" };

describe("web price evidence grounding", () => {
  it("does not let a model supplied product title override the cited product identity", () => {
    const result = verifyOffers(report([offer()]), evidence, ctx);
    expect(result.accepted).toEqual([]);
    expect(result.rejected).toEqual([{ url, reason: "different_product" }]);
  });

  it("requires every numeric model variant token in the quoted product or actual page title", () => {
    const variantUrl = "https://shop.example/phone";
    const variantEvidence: Evidence = new Map([
      ["shop.example/phone", {
        title: "Phone X100",
        texts: ["Phone X100 128GB. 349 EUR. Also available: X100 256GB."],
      }],
    ]);
    const wrongVariant = verifyOffers(report([offer({
      url: variantUrl,
      productTitle: "Phone X100 256GB",
      price: 349,
      quote: "Phone X100 128GB. 349 EUR.",
    })]), variantEvidence, { ...ctx, model: "X100 256GB" });
    expect(wrongVariant.accepted).toEqual([]);
    expect(wrongVariant.rejected[0]?.reason).toBe("different_product");

    const differentProductElsewhere: Evidence = new Map([
      ["shop.example/headphones", {
        title: "Sony WH-1000XM4 headphones",
        texts: ["Sony WH-1000XM4 headphones. 349 EUR. See our Sony WH-1000XM5 accessories."],
      }],
    ]);
    const unrelatedMention = verifyOffers(report([offer({
      productTitle: "Sony WH-1000XM5",
      quote: "Sony WH-1000XM4 headphones. 349 EUR.",
    })]), differentProductElsewhere, ctx);
    expect(unrelatedMention.accepted).toEqual([]);
    expect(unrelatedMention.rejected[0]?.reason).toBe("different_product");
  });

  it("accepts an exact model variant in the quoted product", () => {
    const variant = "Phone X100 256GB. 349 EUR.";
    const result = verifyOffers(report([offer({
      productTitle: "Model supplied unrelated title",
      quote: variant,
    })]), new Map([["shop.example/headphones", { title: "Phone family", texts: [variant] }]]),
    { ...ctx, model: "X100 256GB" });
    expect(result.accepted).toHaveLength(1);
  });

  it("uses a page title or grounded quote instead of the model supplied product title", () => {
    const result = verifyOffers(report([offer({
      productTitle: "Unverified model supplied title",
      quote: "349 EUR",
    })]), new Map([["shop.example/headphones", { texts: ["349 EUR"] }]]), { ...ctx, model: undefined });
    expect(result.accepted[0]?.title).toBe("349 EUR");
  });

  it("requires an explicit price and currency pair in the cited quote", () => {
    const result = verifyOffers(report([offer({
      currency: "BGN",
      quote: "Sony WH-1000XM5 headphones. SKU 349. Original packaging included.",
    })]), new Map([["shop.example/headphones", { texts: ["Sony WH-1000XM5 headphones. SKU 349. Original packaging included."] }]]), ctx);
    expect(result.accepted).toEqual([]);
    expect(result.rejected[0]?.reason).toBe("currency_not_in_quote");

    const relabelled = verifyOffers(report([offer({
      currency: "BGN",
      quote: "Sony WH-1000XM5 headphones. Price: 349,00 €.",
    })]), new Map([["shop.example/headphones", { texts: ["Sony WH-1000XM5 headphones. Price: 349,00 €."] }]]), ctx);
    expect(relabelled.accepted).toEqual([]);
    expect(relabelled.rejected[0]?.reason).toBe("currency_not_in_quote");
  });

  it("accepts EUR and BGN prices when amount and currency are explicit", () => {
    const pages: Evidence = new Map([
      ["shop.example/headphones", { texts: ["Sony WH-1000XM5, 349,00 €."] }],
      ["shop.example/lev", { texts: ["Sony WH-1000XM5, 682,99 лв."] }],
    ]);
    const result = verifyOffers(report([
      offer({ quote: "Sony WH-1000XM5, 349,00 €." }),
      offer({ url: "https://shop.example/lev", price: 682.99, currency: "BGN", quote: "Sony WH-1000XM5, 682,99 лв." }),
    ]), pages, ctx);
    expect(result.accepted.map((item) => item.amount)).toEqual([349, 682.99 / 1.95583]);
  });

  it("rejects deposits, rentals, negative amounts and secondhand offers", () => {
    const quotes = [
      "Sony WH-1000XM5 deposit -349 EUR.",
      "Sony WH-1000XM5 rental 349 EUR/month.",
      "Sony WH-1000XM5 used 349 EUR.",
      "Sony WH-1000XM5 second-hand 349 EUR.",
    ];
    for (const quote of quotes) {
      const result = verifyOffers(report([offer({ quote })]),
        new Map([["shop.example/headphones", { texts: [quote] }]]), ctx);
      expect(result.accepted, quote).toEqual([]);
      expect(result.rejected[0]?.reason, quote).toBe("non_comparable_offer");
    }
  });

  it("rejects Bulgarian deposits, rentals, used items and monthly payments but keeps a real Bulgarian price", () => {
    const quotes = [
      "Sony WH-1000XM5, депозит 349 лв.",
      "Sony WH-1000XM5, 349 лв. под наем.",
      "Sony WH-1000XM5 втора употреба, 349 лв.",
      "Sony WH-1000XM5, месечна вноска 349 лв. на месец.",
      "Sony WH-1000XM5, 349 лв./месец.",
      "Sony WH-1000XM5, капаро 349 лв.",
    ];
    for (const quote of quotes) {
      const result = verifyOffers(report([offer({
        price: 349,
        currency: "BGN",
        quote,
      })]), new Map([["shop.example/headphones", { texts: [quote] }]]), ctx);
      expect(result.accepted, quote).toEqual([]);
      expect(result.rejected[0]?.reason, quote).toBe("non_comparable_offer");
    }

    const validQuote = "Sony WH-1000XM5, цена: 682,99 лв.";
    const accepted = verifyOffers(report([offer({
      price: 682.99,
      currency: "BGN",
      quote: validQuote,
    })]), new Map([["shop.example/headphones", { texts: [validQuote] }]]), ctx);
    expect(accepted.accepted).toHaveLength(1);
    expect(accepted.accepted[0]?.amount).toBeCloseTo(682.99 / 1.95583);
  });

  it("requires a grounded model identity for launch prices too", () => {
    const result = verifyOffers(report([], {
      url,
      price: 349,
      currency: "EUR",
      quote: "Sony WH-1000XM4 headphones. Price: 349,00 €.",
    }), evidence, ctx);
    expect(result.launchPrice).toBeUndefined();

    const wrongVariant = verifyOffers(report([], {
      url,
      price: 349,
      currency: "EUR",
      quote: "Phone X100 128GB. 349 EUR.",
    }), new Map([["shop.example/headphones", {
      title: "Phone X100 128GB",
      texts: ["Phone X100 128GB. 349 EUR."],
    }]]), { ...ctx, model: "X100 256GB" });
    expect(wrongVariant.launchPrice).toBeUndefined();
  });
});
