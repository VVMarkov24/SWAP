import { z } from "zod";
import { priceFor } from "./pricing.ts";

const Effort = z.enum(["low", "medium", "high", "xhigh", "max"]);
const flag = z
  .string()
  .optional()
  .transform((v) => v === "1" || v?.toLowerCase() === "true");
const csv = z
  .string()
  .optional()
  .transform((v) => (v ? v.split(",").map((s) => s.trim()).filter(Boolean) : []));

/**
 * Everything is read from the environment once, validated, and frozen.
 * Model defaults are provisional until a live eval matrix exists (see EVALS.md).
 */
const EnvSchema = z.object({
  ANTHROPIC_API_KEY: z.string().optional(),
  VERIFIER_DISABLED: flag,
  VERIFIER_VISION_MODEL: z.string().default("claude-sonnet-5-5"),
  VERIFIER_VISION_EFFORT: Effort.default("medium"),
  VERIFIER_SEARCH_MODEL: z.string().default("claude-sonnet-5-5"),
  VERIFIER_SEARCH_EFFORT: Effort.default("medium"),
  VERIFIER_LIGHT_MODEL: z.string().default("claude-haiku-5-5"),
  VERIFIER_POLISH: z.string().optional().transform((v) => v !== "0"),
  VERIFIER_MAX_USD_PER_VALUATION: z.coerce.number().positive().default(1.0),
  VERIFIER_MAX_USD_PER_OWNER_PER_DAY: z.coerce.number().positive().default(3.0),
  VERIFIER_MAX_USD_PER_DAY: z.coerce.number().positive().default(50),
  VERIFIER_MAX_SEARCHES: z.coerce.number().int().min(0).max(5).default(3),
  VERIFIER_MAX_FETCHES: z.coerce.number().int().min(0).max(5).default(3),
  VERIFIER_PRICE_ALLOWED_DOMAINS: csv,
  VERIFIER_PRICE_BLOCKED_DOMAINS: csv,
  VERIFIER_MEDIA_ROOT: z.string().optional(),
  VERIFIER_MEDIA_ALLOWED_HOSTS: csv,
  VERIFIER_FFMPEG_PATH: z.string().min(1).default("ffmpeg"),
  VERIFIER_VIDEO_TIMEOUT_MS: z.coerce.number().int().positive().default(30_000),
  VERIFIER_MAX_VIDEO_SECONDS: z.coerce.number().positive().max(600).default(180),
  VERIFIER_CACHE_TTL_SECONDS: z.coerce.number().int().min(0).default(6 * 3600),
  VERIFIER_DEFAULT_MARKET: z.string().length(2).default("BG"),
  VERIFIER_DEADLINE_MS: z.coerce.number().int().positive().default(240_000),
});

export type VerifierConfig = {
  disabled: boolean;
  models: { vision: string; search: string; light: string };
  effort: { vision: z.infer<typeof Effort>; search: z.infer<typeof Effort> };
  polish: boolean;
  budget: { perValuationUsd: number; perOwnerPerDayUsd: number; globalPerDayUsd: number };
  search: { maxSearches: number; maxFetches: number; allowedDomains: string[]; blockedDomains: string[]; maxContentTokens: number };
  media: {
    root?: string;
    allowedHosts: string[];
    maxPhotos: number;
    maxFrames: number;
    maxFramesPerVideo: number;
    maxLongEdgePx: number;
    maxInputBytes: number;
    ffmpegPath: string;
    videoTimeoutMs: number;
    maxVideoSeconds: number;
  };
  timeouts: { visionMs: number; searchMs: number; lightMs: number; deadlineMs: number };
  maxTokens: { vision: number; search: number; light: number };
  maxPauseContinuations: number;
  cacheTtlSeconds: number;
  defaultMarket: string;
};

export function loadConfig(env: Record<string, string | undefined> = process.env): VerifierConfig {
  const e = EnvSchema.parse(env);
  if (e.VERIFIER_PRICE_ALLOWED_DOMAINS.length && e.VERIFIER_PRICE_BLOCKED_DOMAINS.length) {
    throw new Error("Set VERIFIER_PRICE_ALLOWED_DOMAINS or VERIFIER_PRICE_BLOCKED_DOMAINS, not both (the API rejects both).");
  }
  // Keep legacy Opus environment values working, but never send an Opus model
  // id to the provider. Route each stage to its current supported model tier.
  const stageModel = (model: string, fallback: string) =>
    /^claude-opus-/i.test(model) ? fallback : model;
  const models = {
    vision: stageModel(e.VERIFIER_VISION_MODEL, "claude-sonnet-5-5"),
    search: stageModel(e.VERIFIER_SEARCH_MODEL, "claude-sonnet-5-5"),
    light: stageModel(e.VERIFIER_LIGHT_MODEL, "claude-haiku-5-5"),
  };
  const cfg: VerifierConfig = {
    disabled: e.VERIFIER_DISABLED,
    models,
    effort: { vision: e.VERIFIER_VISION_EFFORT, search: e.VERIFIER_SEARCH_EFFORT },
    polish: e.VERIFIER_POLISH,
    budget: {
      perValuationUsd: e.VERIFIER_MAX_USD_PER_VALUATION,
      perOwnerPerDayUsd: e.VERIFIER_MAX_USD_PER_OWNER_PER_DAY,
      globalPerDayUsd: e.VERIFIER_MAX_USD_PER_DAY,
    },
    search: {
      maxSearches: e.VERIFIER_MAX_SEARCHES,
      maxFetches: e.VERIFIER_MAX_FETCHES,
      allowedDomains: e.VERIFIER_PRICE_ALLOWED_DOMAINS,
      blockedDomains: e.VERIFIER_PRICE_BLOCKED_DOMAINS,
      maxContentTokens: 6000,
    },
    media: {
      root: e.VERIFIER_MEDIA_ROOT,
      allowedHosts: e.VERIFIER_MEDIA_ALLOWED_HOSTS,
      maxPhotos: 8,
      maxFrames: 6,
      maxFramesPerVideo: 4,
      maxLongEdgePx: 1280,
      maxInputBytes: 20 * 1024 * 1024,
      ffmpegPath: e.VERIFIER_FFMPEG_PATH,
      videoTimeoutMs: e.VERIFIER_VIDEO_TIMEOUT_MS,
      maxVideoSeconds: e.VERIFIER_MAX_VIDEO_SECONDS,
    },
    timeouts: { visionMs: 90_000, searchMs: 120_000, lightMs: 30_000, deadlineMs: e.VERIFIER_DEADLINE_MS },
    maxTokens: { vision: 12_000, search: 8_000, light: 2_000 },
    maxPauseContinuations: 2,
    cacheTtlSeconds: e.VERIFIER_CACHE_TTL_SECONDS,
    defaultMarket: e.VERIFIER_DEFAULT_MARKET.toUpperCase(),
  };
  // Fail closed: a model without a known price cannot be budgeted.
  for (const m of Object.values(cfg.models)) priceFor(m);
  return cfg;
}
