import type Anthropic from "@anthropic-ai/sdk";
import { convert, normalizeCurrency } from "./currency.ts";
import { looksLikeInjection } from "./safety.ts";
import type { PriceReport } from "./schemas.ts";

/**
 * Number grounding for web prices. An offer survives only if
 *   - its URL was actually returned by the web_search / web_fetch tools in this turn,
 *   - its quote appears verbatim in text we received for that URL (fetched page, search citation, title),
 *   - the price number appears in that quote,
 *   - it is for a new unit, in a currency we can convert exactly, and names the identified model,
 *   - and it is not an outlier against the other offers.
 * Anything the model wrote that we cannot check is dropped.
 */

export type Evidence = Map<string, { texts: string[]; retrievedAt?: string; title?: string }>;

export function normalizeUrl(u: string): string | undefined {
  try {
    const url = new URL(u.trim());
    if (url.protocol !== "https:" && url.protocol !== "http:") return undefined;
    url.hash = "";
    for (const k of [...url.searchParams.keys()]) if (/^(utm_|gclid|fbclid)/i.test(k)) url.searchParams.delete(k);
    const host = url.hostname.toLowerCase().replace(/^www\./, "");
    const p = url.pathname.replace(/\/+$/, "");
    return `${host}${p}${url.search}`;
  } catch {
    return undefined;
  }
}

export function domainOf(u: string): string {
  try {
    return new URL(u).hostname.toLowerCase().replace(/^www\./, "");
  } catch {
    return "";
  }
}

export function collectEvidence(messages: Anthropic.Message[]): Evidence {
  const ev: Evidence = new Map();
  const add = (url: string, text: string | undefined, extra?: { retrievedAt?: string | null; title?: string | null }) => {
    const key = normalizeUrl(url);
    if (!key) return;
    const e = ev.get(key) ?? { texts: [] };
    if (text) e.texts.push(text);
    if (extra?.retrievedAt) e.retrievedAt = extra.retrievedAt;
    if (extra?.title && !e.title) e.title = extra.title;
    ev.set(key, e);
  };
  for (const msg of messages) {
    for (const block of msg.content) {
      if (block.type === "web_search_tool_result" && Array.isArray(block.content)) {
        for (const r of block.content) add(r.url, r.title, { title: r.title });
      } else if (block.type === "web_fetch_tool_result" && block.content.type === "web_fetch_result") {
        const doc = block.content.content;
        const text = doc.source.type === "text" ? doc.source.data : undefined;
        add(block.content.url, text, { retrievedAt: block.content.retrieved_at, title: doc.title });
      } else if (block.type === "text" && block.citations) {
        for (const c of block.citations) if (c.type === "web_search_result_location") add(c.url, c.cited_text, { title: c.title });
      }
    }
  }
  return ev;
}

export function normText(s: string): string {
  return s.normalize("NFKC").replace(/[   ]/g, " ").replace(/\s+/g, " ").trim().toLowerCase();
}

/** Parses every price-like number in the text, accepting "1 299,00", "1.299,00", "1,299.00", "549.99", "549". */
export function numbersIn(text: string): number[] {
  const out: number[] = [];
  const re = /\d{1,3}(?:[ .,  ]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?/g;
  for (const m of text.normalize("NFKC").matchAll(re)) {
    const raw = m[0].replace(/[   ]/g, "");
    const lastDot = raw.lastIndexOf(".");
    const lastComma = raw.lastIndexOf(",");
    let n: number;
    if (lastDot >= 0 && lastComma >= 0) {
      const dec = Math.max(lastDot, lastComma);
      n = Number(raw.slice(0, dec).replace(/[.,]/g, "") + "." + raw.slice(dec + 1));
    } else {
      const sep = lastDot >= 0 ? "." : lastComma >= 0 ? "," : "";
      const parts = sep ? raw.split(sep) : [raw];
      n = sep && parts.length === 2 && parts[1]!.length <= 2 ? Number(`${parts[0]}.${parts[1]}`) : Number(parts.join(""));
    }
    if (Number.isFinite(n)) out.push(n);
  }
  return out;
}

export function priceInText(price: number, text: string): boolean {
  return numbersIn(text).some((n) => Math.abs(n - price) < 0.011);
}

const CURRENCY_NAMES: Record<string, string[]> = {
  EUR: ["EUR", "EURO", "EUROS", "€"],
  BGN: ["BGN", "LEV", "LEVA", "ЛВ", "ЛВ."],
  USD: ["USD", "$"],
  GBP: ["GBP", "£"],
  RON: ["RON", "LEI"],
  PLN: ["PLN", "ZŁ"],
  CZK: ["CZK", "KČ"],
  HUF: ["HUF", "FT"],
  CHF: ["CHF"],
  RSD: ["RSD", "ДИН"],
  MKD: ["MKD", "ДЕН"],
  TRY: ["TRY", "₺"],
};

const PRICE_NUMBER = String.raw`(?:\d{1,3}(?:[ .,  ]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?)`;

function currencyAmountInText(price: number, currency: string, text: string): boolean {
  const normalized = normalizeCurrency(currency);
  const aliases = CURRENCY_NAMES[normalized];
  if (!aliases) return false;
  const currencyPattern = aliases
    .map((alias) => alias.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"))
    .join("|");
  const marker = String.raw`(?:${currencyPattern})`;
  const patterns = [
    new RegExp(String.raw`(?:^|[^\p{L}\p{N}])${marker}\s*${PRICE_NUMBER}(?=$|[^\p{L}\p{N}])`, "giu"),
    new RegExp(String.raw`(?:^|[^\p{L}\p{N}])${PRICE_NUMBER}\s*${marker}(?=$|[^\p{L}\p{N}])`, "giu"),
  ];
  return patterns.some((pattern) => [...text.normalize("NFKC").matchAll(pattern)].some((match) =>
    !/[-−]\s*\d/u.test(match[0]) && numbersIn(match[0]).some((amount) => Math.abs(amount - price) < 0.011),
  ));
}

function hasNonComparableTerms(quote: string): boolean {
  return /(?<![\p{L}\p{N}_])(?:deposit|rental|rent|hire|monthly|weekly|daily|per\s+(?:month|week|day)|used|second[ -]hand|pre[ -]owned|refurb(?:ished)?|installments?|down\s+payment|втора\s+употреба|употребяван(?:а|о|и)?|под\s+наем|месечн(?:а|и|о)?\s+вноск(?:а|и)?|на\s+месец|месец|депозит|капаро)(?![\p{L}\p{N}_])|\/\s*(?:month|week|day|месец|седмица|ден)(?![\p{L}\p{N}_])/iu.test(quote);
}

/** Model-code-like tokens ("WH-1000XM5" -> "wh1000xm5") used to check an offer is the same product. */
export function identTokens(model: string | undefined): string[] {
  if (!model) return [];
  return model
    .split(/[\s/]+/)
    .map((t) => t.toLowerCase().replace(/[^a-z0-9Ѐ-ӿ]/g, ""))
    .filter((t) => t.length >= 2 && /\d/.test(t));
}

const compact = (s: string) => s.toLowerCase().replace(/[^a-z0-9Ѐ-ӿ]/g, "");

function identifiesModel(tokens: string[], quote: string, sourceTitle?: string): boolean {
  if (!tokens.length) return true;
  const quoteText = compact(quote);
  const titleText = compact(sourceTitle ?? "");
  return tokens.every((token) => quoteText.includes(token)) || tokens.every((token) => titleText.includes(token));
}

export type GroundedOffer = { url: string; title: string; amount: number; originalAmount: number; originalCurrency: string; retrievedAt: string; domain: string };
export type RejectedOffer = { url: string; reason: string };

export function verifyOffers(
  report: PriceReport,
  evidence: Evidence,
  ctx: { model?: string; targetCurrency: string; fallbackRetrievedAt: string },
): { accepted: GroundedOffer[]; rejected: RejectedOffer[]; launchPrice?: number } {
  const accepted: GroundedOffer[] = [];
  const rejected: RejectedOffer[] = [];
  const tokens = identTokens(ctx.model);
  const seen = new Set<string>();

  const check = (url: string, quote: string, price: number, currency: string): { reason: string } | { key: string; amount: number } => {
    const key = normalizeUrl(url);
    if (!key) return { reason: "invalid_url" };
    const ev = evidence.get(key);
    if (!ev) return { reason: "url_not_in_tool_results" };
    const q = normText(quote);
    if (!q || q.length > 400) return { reason: "quote_missing" };
    if (!ev.texts.some((t) => normText(t).includes(q))) return { reason: "quote_not_on_page" };
    if (!(price > 0) || !priceInText(price, quote)) return { reason: "price_not_in_quote" };
    if (hasNonComparableTerms(quote) || /(?:^|[^\d])[-−]\d[\d.,\s]*\s*(?:EUR|EURO|€|BGN|LEV|LEVA|ЛВ|\$|USD|GBP|£)\b/iu.test(quote)) {
      return { reason: "non_comparable_offer" };
    }
    if (!currencyAmountInText(price, currency, quote)) return { reason: "currency_not_in_quote" };
    if (looksLikeInjection(quote)) return { reason: "instruction_text" };
    const amount = convert(price, normalizeCurrency(currency), ctx.targetCurrency);
    if (amount === undefined) return { reason: "currency_not_convertible" };
    return { key, amount };
  };

  for (const o of report.offers) {
    if (o.condition !== "new") {
      rejected.push({ url: o.url, reason: "not_new" });
      continue;
    }
    const r = check(o.url, o.quote, o.price, o.currency);
    if ("reason" in r) {
      rejected.push({ url: o.url, reason: r.reason });
      continue;
    }
    if (seen.has(r.key)) continue;
    const ev = evidence.get(r.key)!;
    if (!identifiesModel(tokens, o.quote, ev.title)) {
      rejected.push({ url: o.url, reason: "different_product" });
      continue;
    }
    seen.add(r.key);
    accepted.push({
      url: o.url,
      title: (ev.title ?? o.quote).slice(0, 160),
      amount: r.amount,
      originalAmount: o.price,
      originalCurrency: normalizeCurrency(o.currency),
      retrievedAt: ev.retrievedAt ?? ctx.fallbackRetrievedAt,
      domain: domainOf(o.url),
    });
  }

  const kept = dropOutliers(accepted, rejected);

  let launchPrice: number | undefined;
  if (report.launchPrice) {
    const l = report.launchPrice;
    const r = check(l.url, l.quote, l.price, l.currency);
    if ("amount" in r) {
      const ev = evidence.get(r.key)!;
      if (identifiesModel(tokens, l.quote, ev.title)) launchPrice = r.amount;
    }
  }
  return { accepted: kept, rejected, launchPrice };
}

function dropOutliers(offers: GroundedOffer[], rejected: RejectedOffer[]): GroundedOffer[] {
  if (offers.length < 2) return offers;
  const sorted = offers.map((o) => o.amount).sort((a, b) => a - b);
  if (offers.length === 2) {
    if (sorted[1]! / sorted[0]! > 2) {
      // Two offers that disagree by more than 2x: we can't tell which is right, so trust neither.
      for (const o of offers) rejected.push({ url: o.url, reason: "inconsistent_pair" });
      return [];
    }
    return offers;
  }
  const mid = Math.floor(sorted.length / 2);
  const median = sorted.length % 2 ? sorted[mid]! : (sorted[mid - 1]! + sorted[mid]!) / 2;
  return offers.filter((o) => {
    const ok = o.amount >= median / 2 && o.amount <= median * 2;
    if (!ok) rejected.push({ url: o.url, reason: "outlier" });
    return ok;
  });
}
