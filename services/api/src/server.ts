import { existsSync } from "node:fs";
import { createContext } from "./bootstrap";
import { loadConfig } from "./config";
import { buildApp } from "./http/app";
import { runGlobal } from "./services/matching";
import { startScheduler } from "./jobs/scheduler";

if (existsSync(".env")) process.loadEnvFile(".env");
const config = loadConfig();
const ctx = await createContext(config);
await runGlobal(ctx); // Reconcile pre-upgrade or no-longer-eligible open offers before serving requests.
const app = await buildApp(ctx);
const scheduler = startScheduler(ctx);
await app.listen({ host: config.host, port: config.port });
for (const sig of ["SIGINT", "SIGTERM"] as const) {
  process.on(sig, () => {
    scheduler.stop();
    void app.close().then(async () => { ctx.spendLedger?.close(); await ctx.db.destroy(); process.exit(0); });
  });
}
