import type { AppContext } from "../context";
import { iso } from "../context";

export type NotificationView = {
  id: number;
  type: string;
  payload: unknown;
  createdAt: string;
  read: boolean;
};

const view = (r: { id: number; type: string; payload: string; created_at: string; read_at: string | null }): NotificationView => ({
  id: r.id,
  type: r.type,
  payload: JSON.parse(r.payload) as unknown,
  createdAt: r.created_at,
  read: r.read_at !== null,
});

/** Notifications for one trader with id > `after`, oldest first. The caller's own rows only. */
export async function listNotifications(
  ctx: AppContext,
  traderId: string,
  q: { after: number; limit: number; unread?: boolean },
): Promise<NotificationView[]> {
  let query = ctx.db
    .selectFrom("notifications")
    .select(["id", "type", "payload", "created_at", "read_at"])
    .where("trader_id", "=", traderId)
    .where("id", ">", q.after)
    .orderBy("id")
    .limit(q.limit);
  if (q.unread) query = query.where("read_at", "is", null);
  return (await query.execute()).map(view);
}

export async function markRead(ctx: AppContext, traderId: string, upToId: number): Promise<number> {
  const r = await ctx.db
    .updateTable("notifications")
    .set({ read_at: iso(ctx) })
    .where("trader_id", "=", traderId)
    .where("id", "<=", upToId)
    .where("read_at", "is", null)
    .executeTakeFirst();
  return Number(r.numUpdatedRows);
}

/**
 * Push seam: hands not-yet-pushed outbox rows to `ctx.push` (APNs later) and marks them. With no sink wired
 * this does nothing, and rows stay unpushed so wiring a sink later delivers the backlog.
 */
export async function dispatchPush(ctx: AppContext, limit = 100): Promise<number> {
  if (!ctx.push) return 0;
  const rows = await ctx.db
    .selectFrom("notifications")
    .select(["id", "trader_id", "type", "payload"])
    .where("pushed_at", "is", null)
    .orderBy("id")
    .limit(limit)
    .execute();
  let sent = 0;
  for (const r of rows) {
    try {
      await ctx.push.send({ id: r.id, traderId: r.trader_id, type: r.type, payload: JSON.parse(r.payload) });
      await ctx.db.updateTable("notifications").set({ pushed_at: iso(ctx) }).where("id", "=", r.id).execute();
      sent++;
    } catch {
      break; // keep order; retry on the next tick
    }
  }
  return sent;
}
