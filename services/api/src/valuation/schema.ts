import { z } from "zod";
import type { ValuationResult } from "@swap/contracts";

const money = z.object({ amount: z.number().finite().nonnegative(), currency: z.string().min(3).max(3) });
const moneyRange = z
  .object({ low: z.number().finite().nonnegative(), high: z.number().finite().nonnegative(), currency: z.string().length(3) })
  .refine((r) => r.low <= r.high, "low must be <= high");
const confidence = z.enum(["low", "medium", "high"]);

/** Providers are external (an LLM, eventually): validate what they return before trusting it. */
export const valuationResultSchema = z
  .object({
    status: z.enum(["ok", "needs_more_info", "rejected"]),
    identifiedProduct: z.object({ brand: z.string().optional(), model: z.string().optional(), confidence }).optional(),
    currentNewPrice: z
      .object({
        low: z.number().nonnegative(),
        high: z.number().nonnegative(),
        currency: z.string().length(3),
        sources: z.array(
          z.object({ title: z.string(), url: z.string(), price: money.optional(), retrievedAt: z.string() }),
        ),
      })
      .optional(),
    estimatedPurchasePrice: moneyRange.optional(),
    estimatedValue: moneyRange.optional(),
    confidence,
    reasoning: z.string(),
    detectedDefects: z.array(
      z.object({
        description: z.string(),
        source: z.enum(["photo", "video", "text"]),
        severity: z.enum(["cosmetic", "minor", "major"]),
        mediaId: z.string().optional(),
      }),
    ),
    mismatches: z.array(z.string()),
    suggestedDescription: z.string().max(5000).optional(),
    questionsForSeller: z.array(z.string()).optional(),
    rejectionReason: z.string().optional(),
    model: z.string(),
    createdAt: z.string(),
  })
  .superRefine((r, ctx) => {
    if (r.status === "ok" && !r.estimatedValue) {
      ctx.addIssue({ code: "custom", message: "status ok requires estimatedValue", path: ["estimatedValue"] });
    }
  });

export function parseValuationResult(raw: unknown): ValuationResult {
  return valuationResultSchema.parse(raw) as ValuationResult;
}
