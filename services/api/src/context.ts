import { EventEmitter } from "node:events";
import { createHash, randomUUID } from "node:crypto";
import type { Transaction } from "kysely";
import type { ValuationProvider } from "@swap/contracts";
import type { Config } from "./config";
import type { Db } from "./db";
import type { Database } from "./db/types";
import type { NotificationType } from "./services/notification-types";

export type Clock = () => Date;

/** Delivery seam for push (APNs later). Today nothing is wired; the outbox rows are still written. */
export interface PushSink {
  send(n: { id: number; traderId: string; type: string; payload: unknown }): Promise<void>;
}

export type AppContext = {
  config: Config;
  db: Db;
  clock: Clock;
  provider: ValuationProvider;
  spendLedger?: { close(): void };
  /** Wakes SSE streams after a commit. Never a source of truth: the notifications table is. */
  bus: EventEmitter;
  push: PushSink | null;
};

export const newId = (): string => randomUUID();
export const sha256 = (s: string): string => createHash("sha256").update(s).digest("hex");
export const iso = (ctx: Pick<AppContext, "clock">): string => ctx.clock().toISOString();
export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type Tx = {
  trx: Transaction<Database>;
  /** Writes a notification row inside the transaction (transactional outbox). */
  notify(traderId: string, type: NotificationType, payload: Record<string, unknown>): Promise<void>;
};

/**
 * Runs `fn` in a DB transaction. Notifications written through `tx.notify` commit atomically with the change
 * and wake SSE streams after commit.
 *
 * SQLite note: transactions are deferred, so a transaction that must be race-safe has to make a WRITE its
 * first statement (that takes the write lock under busy_timeout instead of failing on a stale snapshot).
 * Every race-sensitive path in this API starts with a conditional UPDATE for that reason.
 */
export async function withTx<T>(ctx: AppContext, fn: (tx: Tx) => Promise<T>): Promise<T> {
  let wake = false;
  const result = await ctx.db.transaction().execute(async (trx) => {
    const tx: Tx = {
      trx,
      async notify(traderId, type, payload) {
        wake = true;
        await trx
          .insertInto("notifications")
          .values({
            trader_id: traderId,
            type,
            payload: JSON.stringify(payload),
            created_at: iso(ctx),
            read_at: null,
            pushed_at: null,
          })
          .execute();
      },
    };
    return fn(tx);
  });
  if (wake) ctx.bus.emit("notify");
  return result;
}
