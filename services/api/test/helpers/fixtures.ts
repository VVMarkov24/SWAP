import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { ValuationProvider } from "@swap/contracts";
import { createContext } from "../../src/bootstrap";
import { loadConfig } from "../../src/config";
import { iso, newId, type AppContext } from "../../src/context";
import { createListing } from "../../src/services/listings";
import { createTrader } from "../../src/services/traders";

export function tmpDir(): string {
  return mkdtempSync(join(tmpdir(), "swap-api-"));
}

export async function makeCtx(
  opts: { dir?: string; provider?: ValuationProvider; env?: Record<string, string>; migrate?: boolean } = {},
): Promise<AppContext> {
  const dir = opts.dir ?? tmpDir();
  const config = loadConfig({
    DATABASE_URL: `sqlite:${join(dir, "test.db")}`,
    UPLOAD_DIR: join(dir, "uploads"),
    LOG_LEVEL: "silent",
    VALUATION_BACKOFF_MS: "0",
    ...opts.env,
  });
  return createContext(config, { provider: opts.provider, migrate: opts.migrate });
}

export const trader = (ctx: AppContext, name: string, isTest = false) => createTrader(ctx, { displayName: name, isTest });

/** A published listing with a frozen value band, bypassing upload and valuation (they have their own tests). */
export async function publish(ctx: AppContext, ownerId: string, title: string, value?: [number, number]): Promise<string> {
  const row = await createListing(ctx, ownerId, { title, category: "tech", description: "", declaredDefects: [] });
  await ctx.db
    .updateTable("listings")
    .set({
      status: "published",
      published_at: iso(ctx),
      value_low: value?.[0] ?? null,
      value_high: value?.[1] ?? null,
      value_currency: value ? "EUR" : null,
      value_confidence: value ? "medium" : null,
    })
    .where("id", "=", row.id)
    .execute();
  await ctx.db.insertInto("media").values({ id: newId(), listing_id: row.id, kind: "photo", mime_type: "image/png", path: "x.png", size_bytes: 1, source_video_id: null, at_seconds: null, created_at: iso(ctx) }).execute();
  return row.id;
}

/** Minimal valid PNG header + padding. */
export const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(64)]);

export function multipartBody(fields: Record<string, string>, file: { name: string; type: string; data: Buffer }) {
  const boundary = "----swaptest" + Math.random().toString(16).slice(2);
  const parts: Buffer[] = [];
  for (const [k, v] of Object.entries(fields)) {
    parts.push(Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="${k}"\r\n\r\n${v}\r\n`));
  }
  parts.push(Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="${file.name}"\r\nContent-Type: ${file.type}\r\n\r\n`));
  parts.push(file.data, Buffer.from(`\r\n--${boundary}--\r\n`));
  return { payload: Buffer.concat(parts), headers: { "content-type": `multipart/form-data; boundary=${boundary}` } };
}
