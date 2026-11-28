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

export class DailyLedger {
  private day = "";
  private perOwner = new Map<string, number>();
  private total = 0;
  constructor(private readonly now: () => Date = () => new Date()) {}

  private roll(): void {
    const d = this.now().toISOString().slice(0, 10);
    if (d !== this.day) {
      this.day = d;
      this.perOwner.clear();
      this.total = 0;
    }
  }
  spentBy(ownerId: string): number {
    this.roll();
    return this.perOwner.get(ownerId) ?? 0;
  }
  spentTotal(): number {
    this.roll();
    return this.total;
  }
  add(ownerId: string, usd: number): void {
    this.roll();
    this.perOwner.set(ownerId, (this.perOwner.get(ownerId) ?? 0) + usd);
    this.total += usd;
  }
}

export type CallRecord = { purpose: string; model: string; usd: number; exposure: boolean; inputTokens: number; outputTokens: number; searches: number };

/** Budget for one valuation. Reserve before a call; settle with the real cost, or with the reservation as exposure if the cost is unknown. */
export class ValuationBudget {
  readonly calls: CallRecord[] = [];
  private spent = 0;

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

  /** Throws BudgetExceededError if the worst case of the next call would cross any cap. */
  assertCanSpend(worstCaseUsd: number): void {
    const v = this.capUsd - this.spent;
    if (worstCaseUsd > v) throw new BudgetExceededError("valuation", worstCaseUsd, v);
    const o = this.ownerCapUsd - this.ledger.spentBy(this.ownerId);
    if (worstCaseUsd > o) throw new BudgetExceededError("owner", worstCaseUsd, o);
    const g = this.globalCapUsd - this.ledger.spentTotal();
    if (worstCaseUsd > g) throw new BudgetExceededError("global", worstCaseUsd, g);
  }

  record(rec: CallRecord): void {
    this.calls.push(rec);
    this.spent += rec.usd;
    this.ledger.add(this.ownerId, rec.usd);
  }
}
