/**
 * Currency handling without a live FX feed. Bulgaria uses the euro since 1 January 2026; the lev was
 * converted at the legally fixed rate 1 EUR = 1.95583 BGN, so BGN amounts (old receipts, old listings)
 * convert exactly. Any other cross-currency amount is dropped rather than guessed.
 */
const BGN_PER_EUR = 1.95583;

const MARKET_CURRENCY: Record<string, string> = {
  BG: "EUR", AT: "EUR", BE: "EUR", HR: "EUR", CY: "EUR", EE: "EUR", FI: "EUR", FR: "EUR", DE: "EUR", GR: "EUR",
  IE: "EUR", IT: "EUR", LV: "EUR", LT: "EUR", LU: "EUR", MT: "EUR", NL: "EUR", PT: "EUR", SK: "EUR", SI: "EUR", ES: "EUR",
  GB: "GBP", US: "USD", RO: "RON", PL: "PLN", CZ: "CZK", HU: "HUF", CH: "CHF", RS: "RSD", MK: "MKD", TR: "TRY",
};

export function currencyForMarket(country: string): string {
  return MARKET_CURRENCY[country.toUpperCase()] ?? "EUR";
}

const ALIASES: Record<string, string> = { "€": "EUR", EURO: "EUR", "ЛВ": "BGN", "ЛВ.": "BGN", LEV: "BGN", LEVA: "BGN", "$": "USD", "£": "GBP" };

export function normalizeCurrency(c: string): string {
  const u = c.trim().toUpperCase();
  return ALIASES[u] ?? u;
}

/** Returns undefined when the pair cannot be converted exactly. */
export function convert(amount: number, from: string, to: string): number | undefined {
  const f = normalizeCurrency(from);
  const t = normalizeCurrency(to);
  if (!Number.isFinite(amount) || amount < 0) return undefined;
  if (f === t) return amount;
  if (f === "BGN" && t === "EUR") return amount / BGN_PER_EUR;
  if (f === "EUR" && t === "BGN") return amount * BGN_PER_EUR;
  return undefined;
}

/** Rounds to a "human" price: whole units below 100, steps of 5 up to 1000, steps of 10 above. */
export function roundPrice(x: number): number {
  if (x < 100) return Math.max(1, Math.round(x));
  if (x < 1000) return Math.round(x / 5) * 5;
  return Math.round(x / 10) * 10;
}
