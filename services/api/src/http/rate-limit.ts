import type { FastifyRequest } from "fastify";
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

/** Executable route policy; each named scope shares one counter across its routes. */
export type RouteRateLimit = { scope: string; max: number; key: "ip" | "trader" };

declare module "fastify" {
  interface FastifyContextConfig {
    rateLimit?: readonly RouteRateLimit[];
  }
}

export function configuredRateLimits(clock: Clock): (req: FastifyRequest, requiredScope?: string) => void {
  const scopes = new Map<string, { max: number; key: RouteRateLimit["key"]; limit: (caller: string) => void }>();
  return (req, requiredScope) => {
    const rules = req.routeOptions.config.rateLimit;
    if (!rules?.length || requiredScope && !rules.some((r) => r.scope === requiredScope)) {
      throw new Error("Required route rate-limit policy is missing.");
    }
    for (const rule of rules) {
      if (!rule.scope || !Number.isSafeInteger(rule.max) || rule.max < 1 || !["ip", "trader"].includes(rule.key)) {
        throw new Error("Invalid route rate-limit policy.");
      }
      let scope = scopes.get(rule.scope);
      if (!scope) {
        scope = { max: rule.max, key: rule.key, limit: limitPerMinute(rule.max, clock) };
        scopes.set(rule.scope, scope);
      } else if (scope.max !== rule.max || scope.key !== rule.key) {
        throw new Error("Inconsistent route rate-limit scope.");
      }
      const caller = rule.key === "ip" ? req.ip : req.trader?.id;
      if (!caller) throw new Error("Required rate-limit caller identity is missing.");
      scope.limit(caller);
    }
  };
}
