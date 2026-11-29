import type { Db } from "../db";
import { AppError } from "../errors";

/** Blocks apply to every pair in a cycle, including people who are not adjacent. */
export async function unsafeParticipants(db: Db, ids: string[]): Promise<boolean> {
  if (!ids.length) return false;
  const blocked = await db.selectFrom("trader_blocks").select("blocker_id").where("blocker_id", "in", ids).where("blocked_id", "in", ids).executeTakeFirst();
  const unavailable = await db.selectFrom("trader_safety").select("trader_id").where("trader_id", "in", ids).where("status", "!=", "active").executeTakeFirst();
  return !!blocked || !!unavailable;
}

export async function hiddenFrom(db: Db, viewer: string, owner: string, listingId?: string): Promise<boolean> {
  if (viewer === owner) return false;
  const blocked = await db.selectFrom("trader_blocks").select("blocker_id").where((eb) => eb.or([
    eb.and([eb("blocker_id", "=", viewer), eb("blocked_id", "=", owner)]),
    eb.and([eb("blocker_id", "=", owner), eb("blocked_id", "=", viewer)]),
  ])).executeTakeFirst();
  const state = await db.selectFrom("trader_safety").select("status").where("trader_id", "=", owner).where("status", "!=", "active").executeTakeFirst();
  const hidden = listingId && await db.selectFrom("listing_moderation").select("listing_id").where("listing_id", "=", listingId).where("hidden", "=", 1).executeTakeFirst();
  return !!blocked || !!state || !!hidden;
}

/** Call after a transaction's first write to prevent stale authenticated requests restoring PII. */
export async function requireActive(db: Db, traderId: string): Promise<void> {
  const state = await db.selectFrom("trader_safety").select("status").where("trader_id", "=", traderId).executeTakeFirst();
  if (state && state.status !== "active") throw new AppError(403, "account_unavailable", "This account is unavailable for marketplace changes.");
}
