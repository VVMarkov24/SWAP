import { execFile } from "node:child_process";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { describe, expect, it } from "vitest";
import { acceptOffer, listOffersForTrader } from "../src/services/offers";
import { setWants } from "../src/services/listings";
import { makeCtx, publish, tmpDir, trader } from "./helpers/fixtures";
import type { AppContext } from "../src/context";

const run = promisify(execFile);
const worker = resolve(dirname(fileURLToPath(import.meta.url)), "helpers/race-worker.ts");

/** A shares a1 with two 2-cycles (A-B and A-C). A has accepted both; B and C accept their offer at the same time. */
async function scenario(ctx: AppContext, tag: string) {
  const [A, B, C] = await Promise.all([trader(ctx, `A${tag}`), trader(ctx, `B${tag}`), trader(ctx, `C${tag}`)]);
  const a1 = await publish(ctx, A.trader.id, "a1", [100, 120]);
  const b1 = await publish(ctx, B.trader.id, "b1", [100, 120]);
  const c1 = await publish(ctx, C.trader.id, "c1", [100, 120]);
  await setWants(ctx, B.trader.id, b1, { likes: [a1], request: "" });
  await setWants(ctx, C.trader.id, c1, { likes: [a1], request: "" });
  await setWants(ctx, A.trader.id, a1, { likes: [b1, c1], request: "" });
  const offers = await listOffersForTrader(ctx, A.trader.id, "open");
  for (const o of offers) await acceptOffer(ctx, A.trader.id, o.id);
  const withB = offers.find((o) => o.you.receives.id === b1)!.id;
  const withC = offers.find((o) => o.you.receives.id === c1)!.id;
  return { A: A.trader.id, B: B.trader.id, C: C.trader.id, a1, withB, withC };
}

describe("race: two offers sharing an item complete at the same moment", () => {
  it("separate OS processes, separate DB connections: exactly one offer is confirmed, the item is reserved once", async () => {
    const dir = tmpDir();
    const ctx = await makeCtx({ dir });
    const ROUNDS = 8;
    const rounds: Awaited<ReturnType<typeof scenario>>[] = [];
    for (let i = 0; i < ROUNDS; i++) rounds.push(await scenario(ctx, String(i)));

    const startAt = String(Date.now() + 2500); // leave time for both processes to boot
    const jobsFor = (pick: (r: (typeof rounds)[number]) => { traderId: string; offerId: string }) => JSON.stringify(rounds.map(pick));
    const launch = (jobs: string) =>
      run(process.execPath, ["--import", "tsx", worker, dir, startAt, jobs], { cwd: resolve(dirname(worker), "../.."), timeout: 60_000 });
    const [r1, r2] = await Promise.all([
      launch(jobsFor((r) => ({ traderId: r.B, offerId: r.withB }))),
      launch(jobsFor((r) => ({ traderId: r.C, offerId: r.withC }))),
    ]);
    const res1 = JSON.parse(r1.stdout.trim().split("\n").pop()!) as string[];
    const res2 = JSON.parse(r2.stdout.trim().split("\n").pop()!) as string[];

    for (const [i, r] of rounds.entries()) {
      const offers = await ctx.db.selectFrom("offers").select(["id", "status"]).where("id", "in", [r.withB, r.withC]).execute();
      const confirmed = offers.filter((o) => o.status === "confirmed");
      const canceled = offers.filter((o) => o.status === "canceled");
      expect(confirmed, `round ${i}`).toHaveLength(1);
      expect(canceled, `round ${i}`).toHaveLength(1);
      // exactly one of the two accepts succeeded, the other was refused
      expect([res1[i], res2[i]].sort(), `round ${i}`).toEqual(["offer_not_open", "ok"]);
      const a1 = await ctx.db.selectFrom("listings").select("status").where("id", "=", r.a1).executeTakeFirstOrThrow();
      expect(a1.status).toBe("reserved");
      const reservedFromThisRound = await ctx.db
        .selectFrom("offer_participants")
        .innerJoin("offers", "offers.id", "offer_participants.offer_id")
        .select("offers.id")
        .where("offer_participants.give_listing_id", "=", r.a1)
        .where("offers.status", "in", ["confirmed", "handover"])
        .execute();
      expect(reservedFromThisRound).toHaveLength(1);
    }
  });

  it("in one process: concurrent accepts on one connection also yield exactly one winner", async () => {
    const ctx = await makeCtx();
    const r = await scenario(ctx, "x");
    const results = await Promise.allSettled([acceptOffer(ctx, r.B, r.withB), acceptOffer(ctx, r.C, r.withC)]);
    expect(results.filter((x) => x.status === "fulfilled")).toHaveLength(1);
    const confirmed = await ctx.db.selectFrom("offers").select("id").where("status", "=", "confirmed").execute();
    expect(confirmed).toHaveLength(1);
  });
});
