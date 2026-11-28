import type { Clock } from "../context";
import { AppError } from "../errors";

/** A process-local, fixed one-minute window per caller for an individual route. */
export function limitPerMinute(max: number, clock: Clock): (caller: string) => void {
  const requestsByCaller = new Map<string, number>();
  let window = -1;
  return (caller) => {
    const now = clock().getTime();
    const currentWindow = Math.floor(now / 60_000);
    if (currentWindow !== window) {
      requestsByCaller.clear();
      window = currentWindow;
    }
    const count = requestsByCaller.get(caller) ?? 0;
    if (count >= max) {
      const retryAfterSeconds = Math.ceil(((window + 1) * 60_000 - now) / 1000);
      throw new AppError(429, "rate_limited", "Too many requests. Try again shortly.", { retryAfterSeconds });
    }
    requestsByCaller.set(caller, count + 1);
  };
}
