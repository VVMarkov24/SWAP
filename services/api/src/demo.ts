import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { InjectOptions } from "fastify";
import { createContext } from "./bootstrap";
import { loadConfig } from "./config";
import { buildApp } from "./http/app";
import { drainJobs } from "./jobs/valuation";
import { createTrader } from "./services/traders";

const community = [
  ["Ana", "Mechanical keyboard", [1, 2]],
  ["Boris", "Portable speaker", [0]],
  ["Dara", "Headphones", [0]],
  ["Eli", "Desk lamp", [4]],
  ["Ivo", "Chess set", [5]],
  ["Kalin", "Sketching kit", [3]],
  ["Lora", "Guitar pedal", [7]],
  ["Mara", "Hiking backpack", [8]],
  ["Niki", "Board game set", [9]],
  ["Petar", "Camera tripod", [6]],
  ["Raya", "Coffee grinder", [11]],
  ["Simo", "Sports bag", [10]],
  ["Toni", "Model train", [13]],
  ["Viki", "Ceramic bowl", []],
] as const;

// Synthetic placeholder media for the offline smoke test.
const pixel = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+s2ioAAAAASUVORK5CYII=", "base64");
const boundary = "swap-demo-media";
const upload = Buffer.concat([
  Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="demo.png"\r\nContent-Type: image/png\r\n\r\n`),
  pixel,
  Buffer.from(`\r\n--${boundary}--\r\n`),
]);

type Offer = {
  id: string;
  size: number;
  status: string;
  you: { receives: { id: string } };
  handover?: { codeToShare: string };
};

async function demo() {
  const dir = await mkdtemp(join(tmpdir(), "swap-demo-"));
  try {
    const ctx = await createContext(loadConfig({
      DATABASE_URL: "sqlite::memory:", UPLOAD_DIR: dir, LOG_LEVEL: "silent", VALUATION_PROVIDER: "mock",
    }));
    const app = await buildApp(ctx);
    try {
      async function call<T>(token: string, { headers, ...request }: InjectOptions): Promise<T> {
        const response = await app.inject({ ...request, headers: { ...headers, authorization: `Bearer ${token}` } });
        assert.ok(response.statusCode < 300, `${request.method} ${request.url}: ${response.body}`);
        return response.json<T>();
      }

      const people: { id: string; token: string; listing: string; wants: readonly number[] }[] = [];
      for (const [displayName, title, wants] of community) {
        const { token } = await createTrader(ctx, { displayName, isTest: true });
        const { id } = await call<{ id: string }>(token, {
          method: "POST", url: "/listings",
          payload: { title, purchasePrice: { amount: 80, currency: "EUR" }, usageMonths: 6 },
        });
        const listing = `/listings/${id}`;
        await call(token, {
          method: "POST", url: `${listing}/media`, payload: upload,
          headers: { "content-type": `multipart/form-data; boundary=${boundary}` },
        });
        await call(token, { method: "POST", url: `${listing}/submit` });
        people.push({ id, token, listing, wants });
      }
      await drainJobs(ctx);
      for (const p of people) {
        const { items } = await call<{ items: { type: string }[] }>(p.token, { url: "/me/notifications" });
        assert.ok(items.some(({ type }) => type === "valuation_ready"));
        const { status } = await call<{ status: string }>(p.token, { method: "POST", url: `${p.listing}/approve` });
        assert.equal(status, "published");
      }
      for (const p of people) {
        await call(p.token, {
          method: "PUT", url: `${p.listing}/wants`, payload: { likes: p.wants.map((i) => people[i]!.id) },
        });
      }
      const offers = (token: string) => call<{ items: Offer[] }>(token, { url: "/me/offers?status=open" });
      const [ana, boris, dara, eli, , , lora, , , , , , toni] = people;
      const { items: alternatives } = await offers(ana!.token);
      assert.deepEqual(alternatives.map((o) => o.you.receives.id), [boris!.id, dara!.id]);
      assert.deepEqual((await offers(eli!.token)).items.map((o) => o.size), [3]);
      assert.deepEqual((await offers(lora!.token)).items.map((o) => o.size), [4]);
      assert.equal((await offers(toni!.token)).items.length, 0);

      const [primary, alternate] = alternatives.map((o) => `/offers/${o.id}`);
      for (const url of [primary, alternate]) {
        await call(ana!.token, { method: "POST", url: `${url}/accept` });
      }
      assert.equal((await call<Offer>(boris!.token, { method: "POST", url: `${primary}/accept` })).status, "confirmed");
      assert.equal((await call<Offer>(ana!.token, { url: alternate })).status, "canceled");
      const meetup = await call<Offer>(ana!.token, {
        method: "PUT", url: `${primary}/handover`,
        payload: { method: "meetup", place: "Demo meetup spot", at: new Date(Date.now() + 3600_000).toISOString() },
      });
      const other = await call<Offer>(boris!.token, { url: primary });
      await call(boris!.token, { method: "POST", url: `${primary}/handover/receive`, payload: { code: meetup.handover!.codeToShare } });
      const completed = await call<Offer>(ana!.token, {
        method: "POST", url: `${primary}/handover/receive`, payload: { code: other.handover!.codeToShare },
      });
      assert.equal(completed.status, "completed");
      console.log("14 test listings valued and approved. Two competing pairs, a 3-person loop, a 4-person loop, and an unmatched trader verified. One pair completed meetup handover.");
    } finally {
      await app.close();
      await ctx.db.destroy();
    }
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

await demo();
