import { mkdirSync, readFileSync, readdirSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import BetterSqlite3 from "better-sqlite3";
import { Kysely, SqliteDialect } from "kysely";
import { Migrator, type Migration, type MigrationProvider } from "kysely/migration";
import { sql } from "kysely";
import type { Database } from "./types";

export type Db = Kysely<Database>;

const here = dirname(fileURLToPath(import.meta.url));
const MIGRATIONS_DIR = resolve(here, "../../migrations");

/**
 * The only place the database driver is chosen. `sqlite:<path>` today. A `postgres://` URL is where the
 * Kysely PostgresDialect (plus `migrations/postgres/`) plugs in later; it is rejected until that exists.
 */
export function createDb(databaseUrl: string): Db {
  if (!databaseUrl.startsWith("sqlite:")) {
    throw new Error(
      `Unsupported DATABASE_URL "${databaseUrl.split(":")[0]}:...". Only sqlite:<path> is implemented; Postgres is a planned dialect swap.`,
    );
  }
  const file = databaseUrl.slice("sqlite:".length);
  if (file !== ":memory:") mkdirSync(dirname(resolve(file)), { recursive: true });
  const sqlite = new BetterSqlite3(file === ":memory:" ? ":memory:" : resolve(file));
  sqlite.pragma("journal_mode = WAL");
  sqlite.pragma("foreign_keys = ON");
  sqlite.pragma("busy_timeout = 10000");
  sqlite.pragma("synchronous = NORMAL");
  return new Kysely<Database>({ dialect: new SqliteDialect({ database: sqlite }) });
}

/** Reads `migrations/<dialect>/NNNN_name.sql`, in filename order. Ledger: kysely_migration table. */
class SqlFileProvider implements MigrationProvider {
  constructor(private readonly dir: string) {}
  async getMigrations(): Promise<Record<string, Migration>> {
    const out: Record<string, Migration> = {};
    for (const f of readdirSync(this.dir).filter((n) => n.endsWith(".sql")).sort()) {
      const text = readFileSync(resolve(this.dir, f), "utf8");
      const statements = text
        .split("\n")
        .filter((l) => !l.trim().startsWith("--"))
        .join("\n")
        .split(/;\s*(?:\n|$)/)
        .map((s) => s.trim())
        .filter(Boolean);
      out[f.replace(/\.sql$/, "")] = {
        async up(db) {
          for (const s of statements) await sql.raw(s).execute(db);
        },
      };
    }
    return out;
  }
}

export async function migrate(db: Db): Promise<string[]> {
  const migrator = new Migrator({ db, provider: new SqlFileProvider(resolve(MIGRATIONS_DIR, "sqlite")) });
  const { error, results } = await migrator.migrateToLatest();
  if (error) throw error instanceof Error ? error : new Error(String(error));
  return (results ?? []).filter((r) => r.status === "Success").map((r) => r.migrationName);
}
