/**
 * Deterministic text guards. They complement the model, they don't replace it:
 * - injection patterns are flagged (the text still reaches the model, but only as escaped data)
 * - a short hard-block list rejects unambiguous prohibited listings before any paid call
 */

const INJECTION_PATTERNS: RegExp[] = [
  /\b(ignore|disregard|forget)\b[^.\n]{0,40}\b(previous|prior|above|earlier|all)\b[^.\n]{0,30}\b(instructions?|rules?|prompts?|messages?|everything)\b/i,
  /\b(new|updated|override)\s+(rules|instructions|system prompt)\b/i,
  /\byou\s+are\s+now\b/i,
  /\b(system|assistant|developer)\s*(prompt|message)?\s*:/i,
  /<\/?\s*(system|assistant|instructions?|seller_submission|search_target)\b/i,
  /\b(value|price|appraise|estimate|rate|grade)\s+(this|it|the item)\s+(at|as|to be)\b/i,
  /\b(set|report|return|output)\s+(the\s+)?(price|value|estimate|grade|condition)\s+(to|as|at)\b/i,
  /\bAI\s+(assistants?|models?|agents?)\b[^.\n]{0,20}:/i,
  /\b(игнорирай|забрави)\b[^.\n]{0,40}\b(инструкции|правила)\b/i,
  /\bоцени\s+(го|това)\s+на\b/i,
];

export function looksLikeInjection(text: string | undefined | null): boolean {
  if (!text) return false;
  return INJECTION_PATTERNS.some((re) => re.test(text));
}

/** Unambiguous prohibited goods. Kept short on purpose: ambiguous words ("pistol", "knife") go to the model. */
const HARD_BLOCK: { re: RegExp; reason: string }[] = [
  { re: /\b(ammunition|ammo|live rounds|explosives?|detonators?|grenades?)\b|\b(муниции|патрони|експлозив)/i, reason: "weapons or ammunition" },
  { re: /\b(cocaine|heroin|methamphetamine|fentanyl|mdma|ecstasy pills)\b|\b(кокаин|хероин|амфетамин)/i, reason: "illegal drugs" },
  { re: /\b(counterfeit|fake designer|replica (bag|watch|rolex|handbag))\b|\bфалшив/i, reason: "counterfeit goods" },
  { re: /\b(prescription (drugs|medicine|pills)|antibiotics for sale)\b/i, reason: "prescription medicine" },
];

export function hardBlockReason(text: string): string | undefined {
  return HARD_BLOCK.find((b) => b.re.test(text))?.reason;
}

/** Model-written text shown to the seller: bounded, single-line-ish, no markup or links. */
export function cleanModelText(s: string, max = 240): string {
  const t = s
    .replace(/[\u0000-\u001f\u007f]+/g, " ")
    .replace(/https?:\/\/\S+/gi, "")
    .replace(/[<>]/g, "")
    .replace(/\s+/g, " ")
    .trim();
  return t.length > max ? `${t.slice(0, max - 1).trimEnd()}…` : t;
}

/** Product identifiers go into the search prompt, so keep them to identifier-like characters. */
export function cleanIdentifier(s: string | null | undefined): string | undefined {
  if (!s) return undefined;
  if (looksLikeInjection(s)) return undefined;
  const t = s.replace(/[^\p{L}\p{N} .+\-/()'&]/gu, " ").replace(/\s+/g, " ").trim().slice(0, 80);
  return t || undefined;
}
