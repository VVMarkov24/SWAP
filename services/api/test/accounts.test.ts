import BetterSqlite3 from "better-sqlite3";
import { readFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import type { VerifiedAccountIdentity } from "../src/services/accounts";
import { linkVerifiedIdentity } from "../src/services/accounts";
import { createContext } from "../src/bootstrap";
import { sha256 } from "../src/context";
import { migrate } from "../src/db";
import { loadConfig } from "../src/config";
import { authenticate } from "../src/services/traders";
import { makeCtx, publish, tmpDir, trader } from "./helpers/fixtures";

const testIdentity = (issuer: string, subject: string): VerifiedAccountIdentity =>
  ({ issuer, subject }) as VerifiedAccountIdentity;

const migrationsDir = resolve(dirname(fileURLToPath(import.meta.url)), "../migrations/sqlite");

function applyBaselineMigrations(db: BetterSqlite3.Database): void {
  for (const name of ["0001_init", "0002_valuation_reports"]) {
    const contents = readFileSync(join(migrationsDir, `${name}.sql`), "utf8");
    const statements = contents
      .split("\n")
      .filter((line) => !line.trim().startsWith("--"))
      .join("\n")
      .split(/;\s*(?:\n|$)/)
      .map((statement) => statement.trim())
      .filter(Boolean);
    for (const statement of statements) db.exec(statement);
  }
  db.exec("CREATE TABLE kysely_migration (name varchar(255) NOT NULL PRIMARY KEY, timestamp varchar(255) NOT NULL)");
  const insert = db.prepare("INSERT INTO kysely_migration(name, timestamp) VALUES (?, ?)");
  const timestamp = new Date().toISOString();
  insert.run("0001_init", timestamp);
  insert.run("0002_valuation_reports", timestamp);
}

describe("durable account identity foundation", () => {
  it("migrates a populated pre-account database and preserves the device trader and listing across reopen", async () => {
    const dir = tmpDir();
    const databasePath = join(dir, "test.db");
    const token = "legacy-device-secret";
    const traderId = "40000000-0000-4000-8000-000000000001";
    const listingId = "50000000-0000-4000-8000-000000000001";
    const legacyDb = new BetterSqlite3(databasePath);
    legacyDb.pragma("foreign_keys = ON");
    applyBaselineMigrations(legacyDb);
    legacyDb.prepare("INSERT INTO traders(id, display_name, is_test, token_hash, created_at) VALUES (?, ?, ?, ?, ?)")
      .run(traderId, "Existing trader", 0, sha256(token), new Date().toISOString());
    legacyDb.prepare(`INSERT INTO listings (
      id, owner_id, status, version, title, category, description, declared_defects, want_text, created_at, updated_at
    ) VALUES (?, ?, 'published', 1, ?, 'tech', ?, '[]', '', ?, ?)`)
      .run(listingId, traderId, "Existing headphones", "Already published before account linking.", new Date().toISOString(), new Date().toISOString());
    legacyDb.close();

    const config = loadConfig({ DATABASE_URL: `sqlite:${databasePath}`, UPLOAD_DIR: join(dir, "uploads"), LOG_LEVEL: "silent" });
    const ctx = await createContext(config);
    try {
      expect(await ctx.db.selectFrom("accounts").selectAll().execute()).toEqual([]);
      expect((await authenticate(ctx, token))?.id).toBe(traderId);
      expect(await ctx.db.selectFrom("listings").select(["id", "owner_id", "title"]).where("id", "=", listingId).executeTakeFirst())
        .toEqual({ id: listingId, owner_id: traderId, title: "Existing headphones" });

      const linked = await linkVerifiedIdentity(ctx, traderId, testIdentity("https://identity.example", "opaque-sub-123"));
      expect(linked.status).toBe("linked");
      expect(await migrate(ctx.db)).toEqual([]);
    } finally {
      await ctx.db.destroy();
    }

    const reopened = await createContext(config);
    try {
      expect((await authenticate(reopened, token))?.id).toBe(traderId);
      expect(await reopened.db.selectFrom("accounts").selectAll().execute()).toEqual([
        expect.objectContaining({ id: expect.any(String), trader_id: traderId }),
      ]);
      expect(await reopened.db.selectFrom("account_identities").selectAll().execute()).toEqual([
        expect.objectContaining({ issuer: "https://identity.example", subject: "opaque-sub-123" }),
      ]);
      expect(await reopened.db.selectFrom("listings").select("owner_id").where("id", "=", listingId).executeTakeFirst())
        .toEqual({ owner_id: traderId });
    } finally {
      await reopened.db.destroy();
    }
  });

  it("is idempotent for one trader and supports adding a second verified issuer to the same account", async () => {
    const ctx = await makeCtx();
    const { trader: owner, token } = await trader(ctx, "Linked trader");
    const listingId = await publish(ctx, owner.id, "Stored item", [20, 30]);
    const before = await ctx.db.selectFrom("traders").selectAll().where("id", "=", owner.id).executeTakeFirstOrThrow();
    try {
      const idp1 = testIdentity("https://issuer-one.example", "subject-1");
      const first = await linkVerifiedIdentity(ctx, owner.id, idp1);
      const same = await linkVerifiedIdentity(ctx, owner.id, idp1);
      const second = await linkVerifiedIdentity(ctx, owner.id, testIdentity("https://issuer-two.example", "subject-other"));

      expect(first.status).toBe("linked");
      expect(same).toEqual({ accountId: first.accountId, status: "already_linked" });
      expect(second).toEqual({ accountId: first.accountId, status: "linked" });
      expect(await ctx.db.selectFrom("accounts").selectAll().where("trader_id", "=", owner.id).execute()).toHaveLength(1);
      expect(await ctx.db.selectFrom("account_identities").selectAll().where("account_id", "=", first.accountId).execute()).toHaveLength(2);
      expect(await authenticate(ctx, token)).toMatchObject({ token_hash: before.token_hash, id: owner.id });
      expect(await ctx.db.selectFrom("listings").select("owner_id").where("id", "=", listingId).executeTakeFirst()).toEqual({ owner_id: owner.id });
    } finally {
      await ctx.db.destroy();
    }
  });

  it("allows one concurrent claim for an identity and rolls back the losing trader's account", async () => {
    const dir = tmpDir();
    const firstCtx = await makeCtx({ dir });
    const secondCtx = await createContext(firstCtx.config);
    const firstTrader = await trader(firstCtx, "First trader");
    const secondTrader = await trader(firstCtx, "Second trader");
    const identity = testIdentity("https://issuer.example", "same-provider-subject");
    try {
      const outcomes = await Promise.allSettled([
        linkVerifiedIdentity(firstCtx, firstTrader.trader.id, identity),
        linkVerifiedIdentity(secondCtx, secondTrader.trader.id, identity),
      ]);
      const winners = outcomes.filter((o) => o.status === "fulfilled");
      const losers = outcomes.filter((o) => o.status === "rejected");
      expect(winners).toHaveLength(1);
      expect(losers).toHaveLength(1);
      expect((losers[0] as PromiseRejectedResult).reason).toMatchObject({ code: "identity_already_linked", status: 409 });
      expect(await firstCtx.db.selectFrom("accounts").selectAll().execute()).toHaveLength(1);
      expect(await firstCtx.db.selectFrom("account_identities").selectAll().execute()).toHaveLength(1);
      const winner = (await firstCtx.db.selectFrom("accounts").select("trader_id").executeTakeFirstOrThrow()).trader_id;
      expect([firstTrader.trader.id, secondTrader.trader.id]).toContain(winner);
      const loser = winner === firstTrader.trader.id ? secondTrader.trader.id : firstTrader.trader.id;
      await expect(linkVerifiedIdentity(firstCtx, loser, identity)).rejects.toMatchObject({ status: 409, code: "identity_already_linked" });
    } finally {
      await firstCtx.db.destroy();
      await secondCtx.db.destroy();
    }
  });
});
