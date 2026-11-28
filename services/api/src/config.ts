import { z } from "zod";
import { resolve } from "node:path";
import { loadConfig as loadVerifierConfig, type VerifierConfig } from "@swap/verifier";
import type { MatchConfig } from "./matching/types";

const bool = z
  .enum(["true", "false", "1", "0"])
  .transform((v) => v === "true" || v === "1");

const int = (def: number, min = 0) => z.coerce.number().int().min(min).default(def);

const envSchema = z.object({
  HOST: z.string().default("127.0.0.1"),
  PORT: int(8787, 0),
  LOG_LEVEL: z.enum(["fatal", "error", "warn", "info", "debug", "trace", "silent"]).default("info"),
  DATABASE_URL: z.string().default("sqlite:./data/swap.db"),
  UPLOAD_DIR: z.string().default("./uploads"),

  VALUATION_PROVIDER: z.enum(["mock", "verifier"]).default("mock"),
  VALUATION_TIMEOUT_MS: z.coerce.number().int().min(1).optional(),
  VALUATION_MAX_ATTEMPTS: int(3, 1),
  VALUATION_BACKOFF_MS: int(2_000, 0),
  VALUATION_CONCURRENCY: int(2, 1),
  JOB_POLL_MS: int(500, 10),

  MATCH_MAX_CYCLE_LENGTH: int(5, 2),
  MATCH_MAX_OPTIONS: int(20, 1),
  MATCH_ALWAYS_INCLUDE_LONGER: bool.default(false),
  MATCH_SEARCH_BUDGET: int(200_000, 1000),
  VALUE_BAND_MODE: z.enum(["off", "overlap", "midpoint", "either"]).default("either"),
  VALUE_BAND_TOLERANCE: z.coerce.number().min(0).max(1).default(0.35),
  MATCH_INTERVAL_MS: int(60_000, 0),
  OFFER_TTL_HOURS: int(72, 1),

  MAX_PHOTO_BYTES: int(10 * 1024 * 1024, 1),
  MAX_FRAME_BYTES: int(5 * 1024 * 1024, 1),
  MAX_VIDEO_BYTES: int(200 * 1024 * 1024, 1),
  MAX_PHOTOS_PER_LISTING: int(12, 1),
  MAX_VIDEOS_PER_LISTING: int(2, 0),
  MAX_FRAMES_PER_LISTING: int(24, 0),

  RATE_LIMIT_UPLOADS_PER_MIN: int(30, 1),
  RATE_LIMIT_SUBMIT_PER_MIN: int(6, 1),
  RATE_LIMIT_VALUATION_REPORTS_PER_MIN: int(5, 1),
  RATE_LIMIT_AUTH_PER_MIN: int(20, 1),
  SWAP_ADMIN_TRADER_IDS: z.string().default("").transform((s) => [...new Set(s.split(",").map((id) => id.trim()).filter(Boolean))]),
});

export type Config = {
  host: string;
  port: number;
  logLevel: z.infer<typeof envSchema>["LOG_LEVEL"];
  databaseUrl: string;
  uploadDir: string;
  valuationProvider: "mock" | "verifier";
  verifier?: { config: VerifierConfig; apiKey: string };
  valuation: { timeoutMs: number; maxAttempts: number; backoffMs: number; concurrency: number; pollMs: number };
  match: MatchConfig;
  matchIntervalMs: number;
  offerTtlHours: number;
  upload: {
    maxPhotoBytes: number;
    maxFrameBytes: number;
    maxVideoBytes: number;
    maxPhotos: number;
    maxVideos: number;
    maxFrames: number;
  };
  rateLimit: { uploadsPerMin: number; submitPerMin: number; valuationReportsPerMin: number; authPerMin: number };
  adminTraderIds: string[];
};

/** Parse env into a typed config. Throws a readable error on bad values. */
export function loadConfig(env: Record<string, string | undefined> = process.env): Config {
  const parsed = envSchema.safeParse(env);
  if (!parsed.success) {
    const lines = parsed.error.issues.map((i) => `  ${i.path.join(".")}: ${i.message}`);
    throw new Error(`Invalid environment:\n${lines.join("\n")}`);
  }
  const e = parsed.data;
  let verifier: Config["verifier"];
  if (e.VALUATION_PROVIDER === "verifier") {
    const apiKey = env.ANTHROPIC_API_KEY?.trim();
    if (!apiKey) throw new Error("VALUATION_PROVIDER=verifier requires ANTHROPIC_API_KEY. Use VALUATION_PROVIDER=mock for offline development.");
    verifier = {
      apiKey,
      config: loadVerifierConfig({ ...env, VERIFIER_MEDIA_ROOT: resolve(e.UPLOAD_DIR) }),
    };
  }
  return {
    host: e.HOST,
    port: e.PORT,
    logLevel: e.LOG_LEVEL,
    databaseUrl: e.DATABASE_URL,
    uploadDir: e.UPLOAD_DIR,
    valuationProvider: e.VALUATION_PROVIDER,
    verifier,
    valuation: {
      timeoutMs: e.VALUATION_TIMEOUT_MS ?? (verifier ? verifier.config.timeouts.deadlineMs + 1_000 : 60_000),
      maxAttempts: e.VALUATION_MAX_ATTEMPTS,
      backoffMs: e.VALUATION_BACKOFF_MS,
      concurrency: e.VALUATION_CONCURRENCY,
      pollMs: e.JOB_POLL_MS,
    },
    match: {
      maxCycleLength: e.MATCH_MAX_CYCLE_LENGTH,
      maxOptions: e.MATCH_MAX_OPTIONS,
      alwaysIncludeLonger: e.MATCH_ALWAYS_INCLUDE_LONGER,
      searchBudget: e.MATCH_SEARCH_BUDGET,
      valueBand: { mode: e.VALUE_BAND_MODE, tolerance: e.VALUE_BAND_TOLERANCE },
    },
    matchIntervalMs: e.MATCH_INTERVAL_MS,
    offerTtlHours: e.OFFER_TTL_HOURS,
    adminTraderIds: e.SWAP_ADMIN_TRADER_IDS,
    upload: {
      maxPhotoBytes: e.MAX_PHOTO_BYTES,
      maxFrameBytes: e.MAX_FRAME_BYTES,
      maxVideoBytes: e.MAX_VIDEO_BYTES,
      maxPhotos: e.MAX_PHOTOS_PER_LISTING,
      maxVideos: e.MAX_VIDEOS_PER_LISTING,
      maxFrames: e.MAX_FRAMES_PER_LISTING,
    },
    rateLimit: {
      uploadsPerMin: e.RATE_LIMIT_UPLOADS_PER_MIN,
      submitPerMin: e.RATE_LIMIT_SUBMIT_PER_MIN,
      valuationReportsPerMin: e.RATE_LIMIT_VALUATION_REPORTS_PER_MIN,
      authPerMin: e.RATE_LIMIT_AUTH_PER_MIN,
    },
  };
}
