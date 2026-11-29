import { z } from "zod";
import { isIP } from "node:net";
import { resolve } from "node:path";
import { loadConfig as loadVerifierConfig, type VerifierConfig } from "@swap/verifier";
import type { MatchConfig } from "./matching/types";

const bool = z
  .enum(["true", "false", "1", "0"])
  .transform((v) => v === "true" || v === "1");

const int = (def: number, min = 0) => z.coerce.number().int().min(min).default(def);

// There are deliberately no sample addresses, prices or carrier credentials here.
export const custodyPilotSchema = z.object({
  staffed: z.literal(true),
  traderIds: z.array(z.string().uuid()).max(100),
  version: z.string().trim().min(1).max(100),
  custodian: z.string().trim().min(1).max(300),
  operatingHours: z.string().trim().min(1).max(500),
  feeCap: z.object({ amount: z.number().nonnegative(), currency: z.string().regex(/^[A-Z]{3}$/) }).strict(),
  pickupOffices: z.array(z.object({ carrier: z.string().trim().min(1).max(80), officeId: z.string().trim().min(1).max(100), officeName: z.string().trim().min(1).max(200) }).strict()).min(1).max(500),
  hubName: z.string().trim().min(1).max(200),
  hubAddress: z.string().trim().min(1).max(500),
  contact: z.string().trim().min(1).max(300),
  fees: z.string().trim().min(1).max(2000),
  returnProcedure: z.string().trim().min(1).max(4000),
  intakeDeadlineHours: z.number().int().min(1).max(168),
}).strict().refine((p) => new Set(p.pickupOffices.map((o) => `${o.carrier}:${o.officeId}`)).size === p.pickupOffices.length, "Pickup offices must be unique");
export type CustodyPilot = z.infer<typeof custodyPilotSchema>;

const trustedProxies = z.string().default("").transform((s) => s.split(",").map((v) => v.trim()).filter(Boolean)).pipe(z.array(z.string().refine((v) => {
  const [ip, prefix, extra] = v.split("/");
  const version = isIP(ip ?? "");
  return !extra && !!version && (prefix === undefined || /^\d+$/.test(prefix) && Number(prefix) >= (version === 4 ? 8 : 32) && Number(prefix) <= (version === 4 ? 32 : 128));
}, "Use an explicit IP or bounded CIDR (IPv4 /8..32, IPv6 /32..128), never hop counts or trust-all")).max(32));
const serviceKey = z.preprocess((v) => typeof v === "string" && !v.trim() ? undefined : v, z.string().trim().min(32).max(256).optional());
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
  RATE_LIMIT_SERVICE_AUTH_PER_MIN: int(120, 1),
  RATE_LIMIT_DELETION_RECEIPTS_PER_MIN: int(60, 1),
  RATE_LIMIT_ACCOUNT_DELETIONS_PER_MIN: int(6, 1),
  RATE_LIMIT_MEDIA_PER_MIN: int(60, 1),
  SWAP_TRUSTED_PROXIES: trustedProxies,
  SWAP_ADMIN_API_KEY: serviceKey,
  SWAP_OPERATOR_API_KEY: serviceKey,
  SWAP_OPERATOR_TRADER_ID: z.preprocess((v) => v === "" ? undefined : v, z.string().uuid().optional()),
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
  rateLimit: { uploadsPerMin: number; submitPerMin: number; valuationReportsPerMin: number; authPerMin: number; serviceAuthPerMin: number; deletionReceiptsPerMin: number; accountDeletionsPerMin: number; mediaPerMin: number };
  trustedProxies: string[];
  adminApiKey?: string;
  operatorApiKey?: string;
  operatorTraderId?: string;
  adminTraderIds: string[];
  custodyPilot?: CustodyPilot;
  demoCourier?: boolean;
};

/** Parse env into a typed config. Throws a readable error on bad values. */
export function loadConfig(env: Record<string, string | undefined> = process.env): Config {
  const parsed = envSchema.safeParse(env);
  if (!parsed.success) {
    const lines = parsed.error.issues.map((i) => `  ${i.path.join(".")}: ${i.message}`);
    throw new Error(`Invalid environment:\n${lines.join("\n")}`);
  }
  const e = parsed.data;
  const demo = env.SWAP_DEMO_COURIER === "true";
  if (demo && !["development", "test"].includes(env.NODE_ENV ?? "")) throw new Error("SWAP_DEMO_COURIER requires NODE_ENV=development or test; synthetic delivery is never production custody.");
  if (env.NODE_ENV === "production" && e.VALUATION_PROVIDER !== "verifier") {
    throw new Error("VALUATION_PROVIDER=verifier is required when NODE_ENV=production; mock valuation is only available outside production.");
  }
  if (demo && env.SWAP_CUSTODY_PILOT?.trim()) throw new Error("Demo courier cannot override a configured physical pilot.");
  const custodyPilot = demo ? custodyPilotSchema.parse({
    staffed: true, traderIds: [], version: "synthetic-demo-v1", custodian: "SYNTHETIC demo operator", operatingHours: "Simulation only",
    feeCap: { amount: 0, currency: "EUR" }, pickupOffices: [{ carrier: "synthetic-demo", officeId: "demo-office", officeName: "SYNTHETIC demo office" }],
    hubName: "SYNTHETIC demo hub", hubAddress: "Simulation only; DO NOT SEND PARCELS", contact: "demo@example.invalid",
    fees: "Synthetic waived fees; no real payment", returnProcedure: "Simulated operator return with recorded evidence", intakeDeadlineHours: 48,
  }) : env.SWAP_CUSTODY_PILOT?.trim()
    ? custodyPilotSchema.parse(JSON.parse(env.SWAP_CUSTODY_PILOT)) : undefined;
  if (custodyPilot && !demo && e.SWAP_ADMIN_TRADER_IDS.length === 0) throw new Error("SWAP_CUSTODY_PILOT requires configured SWAP_ADMIN_TRADER_IDS operators.");
  if (!!e.SWAP_OPERATOR_API_KEY !== !!e.SWAP_OPERATOR_TRADER_ID) throw new Error("Configure both SWAP_OPERATOR_API_KEY and SWAP_OPERATOR_TRADER_ID.");
  if (e.SWAP_OPERATOR_TRADER_ID && !e.SWAP_ADMIN_TRADER_IDS.includes(e.SWAP_OPERATOR_TRADER_ID)) throw new Error("SWAP_OPERATOR_TRADER_ID must be allowlisted in SWAP_ADMIN_TRADER_IDS.");
  if (e.SWAP_ADMIN_API_KEY && e.SWAP_ADMIN_API_KEY === e.SWAP_OPERATOR_API_KEY) throw new Error("Moderation and custody operator credentials must be different.");
  if (custodyPilot && !demo && !e.SWAP_OPERATOR_API_KEY) throw new Error("SWAP_CUSTODY_PILOT requires a separate SWAP_OPERATOR_API_KEY and SWAP_OPERATOR_TRADER_ID.");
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
    trustedProxies: e.SWAP_TRUSTED_PROXIES,
    adminApiKey: e.SWAP_ADMIN_API_KEY,
    operatorApiKey: e.SWAP_OPERATOR_API_KEY,
    operatorTraderId: e.SWAP_OPERATOR_TRADER_ID,
    custodyPilot,
    demoCourier: demo,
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
      serviceAuthPerMin: e.RATE_LIMIT_SERVICE_AUTH_PER_MIN,
      deletionReceiptsPerMin: e.RATE_LIMIT_DELETION_RECEIPTS_PER_MIN,
      accountDeletionsPerMin: e.RATE_LIMIT_ACCOUNT_DELETIONS_PER_MIN,
      mediaPerMin: e.RATE_LIMIT_MEDIA_PER_MIN,
    },
  };
}
