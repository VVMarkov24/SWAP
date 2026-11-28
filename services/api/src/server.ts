import { existsSync } from "node:fs";
import { createContext } from "./bootstrap";
import { loadConfig } from "./config";
import { buildApp } from "./http/app";
import { startScheduler } from "./jobs/scheduler";

if (existsSync(".env")) process.loadEnvFile(".env");
const config = loadConfig();
const ctx = await createContext(config);
const app = await buildApp(ctx);
const scheduler = startScheduler(ctx);
await app.listen({ host: config.host, port: config.port });
for (const sig of ["SIGINT", "SIGTERM"] as const) {
  process.on(sig, () => {
    scheduler.stop();
    void app.close().then(() => process.exit(0));
  });
}
