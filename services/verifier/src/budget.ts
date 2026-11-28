/**
 * Spend tracking. Three caps: per valuation, per owner per UTC day, global per UTC day.
 * Ledgers are in-memory (one process). A multi-instance deployment must back them with shared storage.
 */

export class BudgetExceededError extends Error {
  constructor(readonly scope: "valuation" | "owner" | "global", readonly neededUsd: number, readonly remainingUsd: number) {
    super(`Budget exceeded (${scope}): need up to $${neededUsd.toFixed(4)}, $${remainingUsd.toFixed(4)} left`);
    this.name = "BudgetExceededError";
  }
}

export type SpendReservation = { readonly id: number; readonly day: string; readonly ownerId: string; readonly usd: number };

type DailySpend = { perOwner: Map<string, number>; total: number; heldByOwner: Map<string, number>; heldTotal: number };

export class DailyLedger {
  private days = new Map<string, DailySpend>();
  private nextReservationID = 0;
  private activeReservations = new Map<number, SpendReservation>();

  constructor(private readonly now: () => Date = () => new Date()) {}

  private currentDay(): string {
    return this.now().toISOString().slice(0, 10);
  }

  private daySpend(day: string): DailySpend {
    let spend = this.days.get(day);
    if (!spend) {
      spend = { perOwner: new Map(), total: 0, heldByOwner: new Map(), heldTotal: 0 };
      this.days.set(day, spend);
    }
    return spend;
  }

  spentBy(ownerId: string): number {
    return this.days.get(this.currentDay())?.perOwner.get(ownerId) ?? 0;
  }

  spentTotal(): number {
    return this.days.get(this.currentDay())?.total ?? 0;
  }

  reserve(ownerId: string, usd: number, ownerCapUsd: number, globalCapUsd: number): SpendReservation {
    const day = this.currentDay();
    const spend = this.daySpend(day);
    const ownerUsed = (spend.perOwner.get(ownerId) ?? 0) + (spend.heldByOwner.get(ownerId) ?? 0);
    const ownerRemaining = ownerCapUsd - ownerUsed;
    if (usd > ownerRemaining) throw new BudgetExceededError("owner", usd, ownerRemaining);
    const globalRemaining = globalCapUsd - spend.total - spend.heldTotal;
    if (usd > globalRemaining) throw new BudgetExceededError("global", usd, globalRemaining);

    spend.heldByOwner.set(ownerId, (spend.heldByOwner.get(ownerId) ?? 0) + usd);
    spend.heldTotal += usd;
    const reservation = { id: ++this.nextReservationID, day, ownerId, usd };
    this.activeReservations.set(reservation.id, reservation);
    return reservation;
  }

  settle(reservation: SpendReservation, actualUsd: number): void {
    if (!this.consumeReservation(reservation)) return;
    const spend = this.days.get(reservation.day);
    if (!spend) return;
    const ownerHeld = (spend.heldByOwner.get(reservation.ownerId) ?? 0) - reservation.usd;
    if (ownerHeld > 1e-12) spend.heldByOwner.set(reservation.ownerId, ownerHeld);
    else spend.heldByOwner.delete(reservation.ownerId);
    spend.heldTotal = Math.max(0, spend.heldTotal - reservation.usd);
    spend.perOwner.set(reservation.ownerId, (spend.perOwner.get(reservation.ownerId) ?? 0) + actualUsd);
    spend.total += actualUsd;
    this.removeEmptyOldDay(reservation.day, spend);
  }

  release(reservation: SpendReservation): void {
    if (!this.consumeReservation(reservation)) return;
    const spend = this.days.get(reservation.day);
    if (!spend) return;
    const ownerHeld = (spend.heldByOwner.get(reservation.ownerId) ?? 0) - reservation.usd;
    if (ownerHeld > 1e-12) spend.heldByOwner.set(reservation.ownerId, ownerHeld);
    else spend.heldByOwner.delete(reservation.ownerId);
    spend.heldTotal = Math.max(0, spend.heldTotal - reservation.usd);
    this.removeEmptyOldDay(reservation.day, spend);
  }

  private removeEmptyOldDay(day: string, spend: DailySpend): void {
    if (day !== this.currentDay() && spend.heldTotal === 0) this.days.delete(day);
  }

  private consumeReservation(reservation: SpendReservation): boolean {
    const active = this.activeReservations.get(reservation.id);
    if (active !== reservation) return false;
    this.activeReservations.delete(reservation.id);
    return true;
  }
}

export type CallRecord = { purpose: string; model: string; usd: number; exposure: boolean; inputTokens: number; outputTokens: number; searches: number };

/** A valuation reserves each call before awaiting the provider and settles it exactly once. */
export class ValuationBudget {
  readonly calls: CallRecord[] = [];
  private spent = 0;
  private held = 0;
  private activeReservations = new Map<number, SpendReservation>();

  constructor(
    private readonly capUsd: number,
    private readonly ownerId: string,
    private readonly ledger: DailyLedger,
    private readonly ownerCapUsd: number,
    private readonly globalCapUsd: number,
  ) {}

  get spentUsd(): number {
    return this.spent;
  }

  reserve(worstCaseUsd: number): SpendReservation {
    const remaining = this.capUsd - this.spent - this.held;
    if (worstCaseUsd > remaining) throw new BudgetExceededError("valuation", worstCaseUsd, remaining);
    const reservation = this.ledger.reserve(this.ownerId, worstCaseUsd, this.ownerCapUsd, this.globalCapUsd);
    this.held += worstCaseUsd;
    this.activeReservations.set(reservation.id, reservation);
    return reservation;
  }

  settle(reservation: SpendReservation, record: CallRecord): void {
    if (this.activeReservations.get(reservation.id) !== reservation) return;
    this.activeReservations.delete(reservation.id);
    this.held = Math.max(0, this.held - reservation.usd);
    this.spent += record.usd;
    this.ledger.settle(reservation, record.usd);
    this.calls.push(record);
  }

  release(reservation: SpendReservation): void {
    if (this.activeReservations.get(reservation.id) !== reservation) return;
    this.activeReservations.delete(reservation.id);
    this.held = Math.max(0, this.held - reservation.usd);
    this.ledger.release(reservation);
  }
}
