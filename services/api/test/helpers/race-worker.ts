// Child process for the race test: own DB connection, accepts at a synchronized wall-clock instant per round.
import { createContext } from "../../src/bootstrap";
import { loadConfig } from "../../src/config";
import { acceptOffer } from "../../src/services/offers";

const [dir, startAt, jobsJson, pilotJson, admins] = process.argv.slice(2) as [string, string, string, string, string];
const jobs = JSON.parse(jobsJson) as { traderId: string; offerId: string }[];
const config = loadConfig({ DATABASE_URL: `sqlite:${dir}/test.db`, UPLOAD_DIR: `${dir}/uploads`, LOG_LEVEL: "silent", SWAP_CUSTODY_PILOT: pilotJson, SWAP_ADMIN_TRADER_IDS: admins, SWAP_OPERATOR_API_KEY: "test-only-operator-service-key-00000000", SWAP_OPERATOR_TRADER_ID: admins.split(",")[0] });
const ctx = await createContext(config, { migrate: false });
const out: string[] = [];
for (const [i, j] of jobs.entries()) {
  const wait = Number(startAt) + i * 150 - Date.now();
  if (wait > 0) await new Promise((r) => setTimeout(r, wait));
  try {
    await acceptOffer(ctx, j.traderId, j.offerId);
    out.push("ok");
  } catch (e) {
    out.push((e as { code?: string }).code ?? "error");
  }
}
console.log(JSON.stringify(out));
await ctx.db.destroy();
