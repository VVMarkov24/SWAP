import { randomBytes } from "node:crypto";
import type { AppContext } from "../context";
import { requireActive } from "./trust-policy";
import { iso, newId, sha256, withTx } from "../context";
import type { TradersTable } from "../db/types";

export type TraderRow = TradersTable;

export type TraderPublic = { id: string; displayName: string; isTest: boolean };

export const toPublicTrader = (t: Pick<TraderRow, "id" | "display_name" | "is_test">): TraderPublic => ({
  id: t.id,
  displayName: t.display_name,
  isTest: t.is_test === 1,
});

/**
 * Issues an anonymous device token. The token is shown once; only its SHA-256 is stored.
 * `isTest` and `token` overrides exist for the seed script and tests, never for the HTTP API.
 */
export async function createTrader(
  ctx: AppContext,
  opts: { displayName?: string; isTest?: boolean; token?: string; id?: string } = {},
): Promise<{ trader: TraderRow; token: string }> {
  const token = opts.token ?? randomBytes(32).toString("base64url");
  const id = opts.id ?? newId();
  const row: TraderRow = {
    id,
    display_name: opts.displayName ?? `Trader ${id.slice(0, 4)}`,
    is_test: opts.isTest ? 1 : 0,
    token_hash: sha256(token),
    created_at: iso(ctx),
  };
  await ctx.db.insertInto("traders").values(row).execute();
  return { trader: row, token };
}

export async function authenticate(ctx: AppContext, token: string): Promise<TraderRow | undefined> {
  return ctx.db.selectFrom("traders").selectAll().where("token_hash", "=", sha256(token)).executeTakeFirst();
}

export async function renameTrader(ctx: AppContext, id: string, displayName: string): Promise<void> {
  await withTx(ctx, async ({ trx }) => {
    await trx.updateTable("traders").set({ display_name: displayName }).where("id", "=", id).execute();
    await requireActive(trx, id);
  });
}

export async function getTraders(ctx: AppContext, ids: string[]): Promise<Map<string, TraderRow>> {
  if (ids.length === 0) return new Map();
  const rows = await ctx.db.selectFrom("traders").selectAll().where("id", "in", [...new Set(ids)]).execute();
  return new Map(rows.map((r) => [r.id, r]));
}
