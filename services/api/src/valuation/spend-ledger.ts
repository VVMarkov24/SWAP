import BetterSqlite3 from "better-sqlite3";
import { BudgetExceededError, DailyLedger } from "@swap/verifier";
import type { SpendReservation } from "@swap/verifier/src/budget";

/** Synchronous verifier seam backed by SQLite, with atomic cross-process reservations.
 * Unsettled reservations survive crashes and count at their maximum for their original UTC day.
 * Never expire a reservation during that day: the provider may already have charged for it.
 */
export class SqliteDailyLedger extends DailyLedger {
  private readonly sqlite: BetterSqlite3.Database;
  private readonly active = new Map<number, SpendReservation>();
  constructor(databaseUrl: string, private readonly clock: () => Date = () => new Date()) {
    super(clock);
    this.sqlite = new BetterSqlite3(databaseUrl.slice("sqlite:".length));
    // The async API may hold a transaction on another connection in this process. Fail closed
    // immediately instead of blocking the JS thread which needs to commit that transaction.
    this.sqlite.pragma("busy_timeout = 0");
    if (databaseUrl === "sqlite::memory:") this.sqlite.exec("CREATE TABLE ai_spend(id INTEGER PRIMARY KEY AUTOINCREMENT, day TEXT NOT NULL, owner_id TEXT NOT NULL, reserved_usd REAL NOT NULL, actual_usd REAL)");
    this.sqlite.prepare("SELECT id FROM ai_spend LIMIT 1").get(); // Migrations must precede construction.
  }
  override spentBy(ownerId: string): number {
    return this.total(this.clock().toISOString().slice(0, 10), ownerId, false);
  }
  override spentTotal(): number { return this.total(this.clock().toISOString().slice(0, 10), undefined, false); }
  private total(day: string, owner?: string, held = true): number {
    const expr = held ? "COALESCE(actual_usd, reserved_usd)" : "COALESCE(actual_usd, 0)";
    const row = this.sqlite.prepare(`SELECT COALESCE(SUM(${expr}), 0) AS total FROM ai_spend WHERE day = ?${owner === undefined ? "" : " AND owner_id = ?"}`)
      .get(...(owner === undefined ? [day] : [day, owner])) as { total: number };
    return row.total;
  }
  override reserve(ownerId: string, usd: number, ownerCapUsd: number, globalCapUsd: number): SpendReservation {
    if (![usd, ownerCapUsd, globalCapUsd].every((n) => Number.isFinite(n) && n >= 0)) throw new Error("Invalid AI budget amount");
    const day = this.clock().toISOString().slice(0, 10);
    return this.sqlite.transaction(() => {
      const ownerRemaining = ownerCapUsd - this.total(day, ownerId);
      if (usd > ownerRemaining) throw new BudgetExceededError("owner", usd, ownerRemaining);
      const globalRemaining = globalCapUsd - this.total(day);
      if (usd > globalRemaining) throw new BudgetExceededError("global", usd, globalRemaining);
      const row = this.sqlite.prepare("INSERT INTO ai_spend(day,owner_id,reserved_usd,actual_usd) VALUES(?,?,?,NULL)").run(day, ownerId, usd);
      const reservation = { id: Number(row.lastInsertRowid), day, ownerId, usd };
      this.active.set(reservation.id, reservation);
      return reservation;
    }).immediate();
  }
  override settle(reservation: SpendReservation, actualUsd: number): void {
    if (this.active.get(reservation.id) !== reservation) return;
    if (!Number.isFinite(actualUsd) || actualUsd < 0) throw new Error("Invalid AI spend amount");
    this.sqlite.prepare("UPDATE ai_spend SET actual_usd = ? WHERE id = ? AND actual_usd IS NULL").run(actualUsd, reservation.id);
    this.active.delete(reservation.id);
  }
  override release(reservation: SpendReservation): void {
    if (this.active.get(reservation.id) !== reservation) return;
    this.sqlite.prepare("DELETE FROM ai_spend WHERE id = ? AND actual_usd IS NULL").run(reservation.id);
    this.active.delete(reservation.id);
  }
  close(): void { this.sqlite.close(); }
}
