import { EventEmitter } from "node:events";
import type { Config } from "./config";
import type { AppContext } from "./context";
import { createDb, migrate } from "./db";
import { createValuationProvider } from "./valuation";

export async function createContext(
  config: Config,
  overrides: Partial<Pick<AppContext, "clock" | "provider" | "push">> & { migrate?: boolean } = {},
): Promise<AppContext> {
  const db = createDb(config.databaseUrl);
  if (overrides.migrate !== false) await migrate(db);
  const bus = new EventEmitter();
  bus.setMaxListeners(0);
  return {
    config,
    db,
    clock: overrides.clock ?? (() => new Date()),
    provider: overrides.provider ?? createValuationProvider(config),
    bus,
    push: overrides.push ?? null,
  };
}
