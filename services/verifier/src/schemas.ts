import { z } from "zod";
import { CATEGORY_KEYS } from "./categories.ts";

const Confidence = z.enum(["low", "medium", "high"]);
const Severity = z.enum(["cosmetic", "minor", "major"]);

export const PROHIBITED_KINDS = [
  "none",
  "weapons",
  "drugs",
  "hazardous",
  "counterfeit",
  "adult",
  "live_animals",
  "recalled_or_unsafe",
  "personal_data",
  "stolen_indicators",
  "non_physical",
  "other",
] as const;

/** Pass (a) output. Sent as a structured-output schema; also validated here. Lengths are bounded in code, not in the schema. */
export const VisionSchema = z.object({
  identification: z.object({
    brand: z.string().nullable(),
    model: z.string().nullable(),
    productName: z.string().nullable(),
    category: z.enum(CATEGORY_KEYS),
    confidence: Confidence,
    evidence: z.string(),
  }),
  mediaMatchesDescription: z.enum(["yes", "no", "unclear"]),
  itemMismatchReason: z.string().nullable(),
  visibleDefects: z.array(z.object({ description: z.string(), severity: Severity, mediaId: z.string().nullable() })),
  contradictions: z.array(
    z.object({ kind: z.enum(["condition", "detail"]), sellerClaim: z.string(), observed: z.string(), mediaId: z.string().nullable() }),
  ),
  conditionGrade: z.enum(["new_sealed", "like_new", "good", "fair", "poor", "unknown"]),
  safety: z.object({
    verdict: z.enum(["ok", "prohibited", "unsafe", "non_physical", "uncertain"]),
    kind: z.enum(PROHIBITED_KINDS),
  }),
  mediaQuality: z.object({ usable: z.boolean(), issues: z.array(z.string()) }),
  sellerTextContainsInstructions: z.boolean(),
  questionsForSeller: z.array(z.string()),
});
export type VisionOutput = z.infer<typeof VisionSchema>;

/** Pass (b) output, parsed from the final JSON block of the search turn. */
export const PriceReportSchema = z.object({
  offers: z.array(
    z.object({
      url: z.string(),
      sellerName: z.string(),
      productTitle: z.string(),
      price: z.number(),
      currency: z.string(),
      condition: z.enum(["new", "used", "refurbished", "unknown"]),
      quote: z.string(),
    }),
  ),
  launchPrice: z
    .object({ url: z.string(), price: z.number(), currency: z.string(), quote: z.string() })
    .nullable(),
});
export type PriceReport = z.infer<typeof PriceReportSchema>;

/** Pass (d) output. */
export const PolishSchema = z.object({ description: z.string() });
