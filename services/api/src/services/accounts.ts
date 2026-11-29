import { z } from "zod";
import { requireActive } from "./trust-policy";
import type { AppContext } from "../context";
import { iso, newId, withTx } from "../context";
import { badRequest, conflict, notFound } from "../errors";

declare const verifiedIdentity: unique symbol;

/**
 * Opaque input for trusted server code after identity-provider verification succeeds.
 * Never build this from client-submitted issuer, subject, email, or profile data.
 */
export type VerifiedAccountIdentity = Readonly<{
  issuer: string;
  subject: string;
  [verifiedIdentity]: true;
}>;

const identitySchema = z.object({
  issuer: z.string().min(1).max(512).refine((s) => s === s.trim(), "issuer must be canonical"),
  subject: z.string().min(1).max(512).refine((s) => s === s.trim(), "subject must be canonical"),
}).strict();

export type AccountLinkResult = { accountId: string; status: "linked" | "already_linked" };

const identityLocks = new Map<string, Promise<void>>();

async function serializeIdentity<T>(key: string, run: () => Promise<T>): Promise<T> {
  const previous = identityLocks.get(key) ?? Promise.resolve();
  let release!: () => void;
  const current = new Promise<void>((resolve) => { release = resolve; });
  identityLocks.set(key, current);
  await previous;
  try {
    return await run();
  } finally {
    release();
    if (identityLocks.get(key) === current) identityLocks.delete(key);
  }
}

function isSqliteBusy(error: unknown): boolean {
  return typeof error === "object" && error !== null && "code" in error
    && String((error as { code: unknown }).code).startsWith("SQLITE_BUSY");
}

/**
 * Binds an already verified external identity to an existing device trader. The caller must have
 * validated the provider signature, issuer, audience, nonce, expiry, and subject before calling.
 * No HTTP route accepts this identity today.
 */
export async function linkVerifiedIdentity(
  ctx: AppContext,
  traderId: string,
  identity: VerifiedAccountIdentity,
): Promise<AccountLinkResult> {
  const parsed = identitySchema.safeParse(identity);
  if (!parsed.success) throw badRequest("invalid_verified_identity", "The verified identity claims are invalid.");
  const { issuer, subject } = parsed.data;
  if (!(await ctx.db.selectFrom("traders").select("id").where("id", "=", traderId).executeTakeFirst())) {
    throw notFound("Trader");
  }

  return serializeIdentity(JSON.stringify([issuer, subject]), async () => {
    for (let attempt = 0; ; attempt++) {
      try {
        return await withTx(ctx, async ({ trx }) => {
          const candidateId = newId();
          // First transaction write takes SQLite's write lock before identity lookup and insert.
          await trx.insertInto("accounts").values({ id: candidateId, trader_id: traderId, created_at: iso(ctx) })
            .onConflict((oc) => oc.column("trader_id").doNothing())
            .execute();

          await requireActive(trx, traderId);
          const account = await trx.selectFrom("accounts").select("id").where("trader_id", "=", traderId).executeTakeFirstOrThrow();
          const existing = await trx.selectFrom("account_identities").select(["account_id"])
            .where("issuer", "=", issuer).where("subject", "=", subject).executeTakeFirst();
          if (existing) {
            if (existing.account_id !== account.id) {
              throw conflict("identity_already_linked", "This verified identity is already linked to another trader.");
            }
            return { accountId: account.id, status: "already_linked" };
          }

          await trx.insertInto("account_identities").values({ issuer, subject, account_id: account.id, created_at: iso(ctx) })
            .onConflict((oc) => oc.columns(["issuer", "subject"]).doNothing())
            .execute();

          const linked = await trx.selectFrom("account_identities").select("account_id")
            .where("issuer", "=", issuer).where("subject", "=", subject).executeTakeFirst();
          if (!linked || linked.account_id !== account.id) {
            throw conflict("identity_already_linked", "This verified identity is already linked to another trader.");
          }
          return { accountId: account.id, status: "linked" };
        });
      } catch (error) {
        // Separate API processes can contend on SQLite's deferred transaction upgrade. Retrying
        // after the winning transaction commits turns that transient lock into the stable unique-key result.
        if (!isSqliteBusy(error) || attempt >= 2) throw error;
        await new Promise((resolve) => setTimeout(resolve, 20 * (attempt + 1)));
      }
    }
  });
}
