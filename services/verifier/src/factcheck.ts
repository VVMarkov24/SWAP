import { looksLikeInjection } from "./safety.ts";

/**
 * "No new facts" check for the polished description. Deliberately strict: a rewrite that fails is
 * dropped (the seller keeps their own text), which costs nothing; a rewrite that invents a fact misleads
 * the person on the other side of the swap.
 *
 * Rules: every number must come from the sources; every content word must match a source word
 * (same word or same 5-letter stem, to allow "scratch"/"scratches" and Bulgarian inflection);
 * every defect the seller declared must still be mentioned; no instruction-like text; bounded length.
 */

const STOPWORDS = new Set(
  (
    "a an the and or but if of to in on at by for with from as is are was were be been being it its this that these those " +
    "there here has have had do does did not no very also just only some any all both each more most much many few " +
    "i my me we our you your he she they them their his her which who whom what when where why how than then so such " +
    "can could will would should may might must shall up down out over under again once about into through during before after " +
    "used use using item still well little bit " +
    "и или но ако на от до в във с със за по при към като е са бил била било били съм си сме сте да не ни ви го я ги " +
    "това тази този тези там тук има няма много малко всички всичко още само също вече който която което които " +
    "аз ти той тя ние вие те мой моя мое мои ваш ваша наш наша"
  ).split(/\s+/),
);

const NEGATIONS = new Set(["not", "no", "never", "without", "don", "doesn", "isn", "cannot", "не", "няма", "без", "никога"]);

export function words(text: string): string[] {
  return (text.normalize("NFKC").toLowerCase().match(/[\p{L}\p{N}]+/gu) ?? []).filter(Boolean);
}

const isNumber = (w: string) => /^\p{N}+$/u.test(w);
const stem = (w: string) => w.slice(0, 5);

export type FactCheckResult = { ok: true } | { ok: false; reason: string; offending?: string[] };

export function checkNoNewFacts(polished: string, sources: string[], declaredDefects: string[]): FactCheckResult {
  const text = polished.trim();
  if (!text) return { ok: false, reason: "empty" };
  if (looksLikeInjection(text)) return { ok: false, reason: "instruction_text" };
  const srcText = sources.join("\n");
  if (text.length > Math.max(400, srcText.length * 2 + 200)) return { ok: false, reason: "too_long" };

  const srcWords = new Set(words(srcText));
  const srcStems = new Set([...srcWords].filter((w) => w.length >= 5).map(stem));
  const outWords = words(text);

  const badNumbers = [...new Set(outWords.filter((w) => isNumber(w) && !srcWords.has(w)))];
  if (badNumbers.length) return { ok: false, reason: "new_numbers", offending: badNumbers };

  const novel = [
    ...new Set(
      outWords.filter((w) => {
        if (isNumber(w) || STOPWORDS.has(w) || w.length < 3) return false;
        if (srcWords.has(w)) return false;
        if (w.length >= 5 && srcStems.has(stem(w))) return false;
        // allow short forms of longer source words ("scratch" vs "scratched" is handled above; "box" vs "boxes" here)
        return ![...srcWords].some((s) => s.length >= 3 && (s.startsWith(w) || w.startsWith(s)) && Math.abs(s.length - w.length) <= 3);
      }),
    ),
  ];
  if (novel.length) return { ok: false, reason: "new_words", offending: novel };

  // Cheap guard against a flipped negation ("not working" -> "working").
  const negations = (ws: string[]) => ws.filter((w) => NEGATIONS.has(w)).length;
  if (negations(words(srcText)) > 0 && negations(outWords) === 0) return { ok: false, reason: "dropped_negation" };

  const outSet = new Set(outWords);
  const outStems = new Set(outWords.filter((w) => w.length >= 5).map(stem));
  for (const d of declaredDefects) {
    const content = words(d).filter((w) => !STOPWORDS.has(w) && w.length >= 3 && !isNumber(w));
    if (!content.length) continue;
    const kept = content.some((w) => outSet.has(w) || (w.length >= 5 && outStems.has(stem(w))));
    if (!kept) return { ok: false, reason: "dropped_defect", offending: [d] };
  }
  return { ok: true };
}
