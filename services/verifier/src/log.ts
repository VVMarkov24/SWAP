import { createHash } from "node:crypto";

/**
 * Logs carry ids (hashed), counts, statuses, cost and timings only. Never seller text, media URIs,
 * model output text or URLs: those can contain personal data.
 */
export type LogFields = Record<string, string | number | boolean | undefined>;
export type Logger = (event: string, fields: LogFields) => void;

export const stderrLogger: Logger = (event, fields) => {
  process.stderr.write(`${JSON.stringify({ ts: new Date().toISOString(), svc: "verifier", event, ...fields })}\n`);
};

export const silentLogger: Logger = () => {};

export function hashId(id: string): string {
  return createHash("sha256").update(`swap-verifier:${id}`).digest("hex").slice(0, 12);
}
