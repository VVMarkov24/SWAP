import { finalizePendingDeletions } from "../services/trust";
import type { AppContext } from "../context";
import { expireCustodyDeadlines } from "../services/delivery";
import { runGlobal } from "../services/matching";
import { dispatchPush } from "../services/notifications";
import { expireDueOffers } from "../services/offers";
import { processDueJobs } from "./valuation";
import { processDueEstimateReviews } from "../services/valuation-reports";

/**
 * In-process background work: valuation jobs (short poll), and the periodic matching pass with offer
 * expiry (long interval). Each task is serialized with itself and never throws out of the timer.
 */
export function startScheduler(ctx: AppContext): { stop(): void } {
  const timers: NodeJS.Timeout[] = [];
  const every = (ms: number, label: string, fn: () => Promise<unknown>) => {
    let running = false;
    const t = setInterval(() => {
      if (running) return;
      running = true;
      fn()
        .catch((err) => console.error(`${label} failed:`, err instanceof Error ? err.message : err))
        .finally(() => {
          running = false;
        });
    }, ms);
    t.unref();
    timers.push(t);
  };
  every(ctx.config.valuation.pollMs, "valuation jobs", async () => {
    await processDueJobs(ctx);
    await dispatchPush(ctx);
  });
  every(ctx.config.valuation.pollMs, "estimate review jobs", async () => {
    await processDueEstimateReviews(ctx);
  });
  every(ctx.config.valuation.pollMs, "custody deadlines", () => expireCustodyDeadlines(ctx));
  every(Math.max(1000, ctx.config.valuation.pollMs), "account deletions", () => finalizePendingDeletions(ctx));
  if (ctx.config.matchIntervalMs > 0) {
    every(ctx.config.matchIntervalMs, "matching pass", async () => {
      await expireDueOffers(ctx);
      await runGlobal(ctx);
    });
  }
  return { stop: () => timers.forEach(clearInterval) };
}
