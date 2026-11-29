import { createContext } from "../../src/bootstrap";
import { loadConfig } from "../../src/config";
import { createOfferFromOption } from "../../src/services/offers";
import type { Option } from "../../src/matching/types";
const [databaseUrl, pilot, admins, option, start] = process.argv.slice(2) as [string, string, string, string, string];
const ctx = await createContext(loadConfig({ DATABASE_URL: databaseUrl, SWAP_CUSTODY_PILOT: pilot, SWAP_ADMIN_TRADER_IDS: admins, SWAP_OPERATOR_API_KEY: "test-only-operator-service-key-00000000", SWAP_OPERATOR_TRADER_ID: admins.split(",")[0], LOG_LEVEL: "silent" }), { migrate: false });
try {
  const wait = Number(start) - Date.now();
  if (wait > 0) await new Promise((resolve) => setTimeout(resolve, wait));
  console.log(JSON.stringify(await createOfferFromOption(ctx, JSON.parse(option) as Option)));
} finally { await ctx.db.destroy(); }
