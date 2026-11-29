import { describe, expect, it } from "vitest";
import type { ValuationProvider, ValuationResult } from "@swap/contracts";
import { drainJobs } from "../src/jobs/valuation";
import { createListing, publishListing, viewListing } from "../src/services/listings";
import { iso, newId, type AppContext } from "../src/context";
import { ownerView } from "../src/services/listing-views";
import { makeCtx, trader } from "./helpers/fixtures";

async function draftWithPhoto(ctx: AppContext, ownerId: string, title = "Vintage camera") {
  const listing = await createListing(ctx, ownerId, { title, category: "tech", description: "", declaredDefects: [] });
  await ctx.db.insertInto("media").values({
    id: newId(), listing_id: listing.id, kind: "photo", mime_type: "image/png", path: "test.png",
    size_bytes: 1, source_video_id: null, at_seconds: null, created_at: iso(ctx),
  }).execute();
  return listing;
}

describe("instant listing publish", () => {
  it("requires a photo and publishes immediately while the estimate is pending", async () => {
    const ctx = await makeCtx();
    const owner = await trader(ctx, "Ana");
    const draft = await createListing(ctx, owner.trader.id, { title: "Camera", category: "tech", description: "", declaredDefects: [] });

    await expect(publishListing(ctx, owner.trader.id, draft.id)).rejects.toMatchObject({ code: "photo_required" });
    expect((await ctx.db.selectFrom("listings").select("status").where("id", "=", draft.id).executeTakeFirstOrThrow()).status).toBe("draft");

    const withPhoto = await draftWithPhoto(ctx, owner.trader.id);
    const published = await publishListing(ctx, owner.trader.id, withPhoto.id);
    expect(published.status).toBe("published");
    expect(published.value_low).toBeNull();
    expect(await ctx.db.selectFrom("valuation_jobs").select("id").where("listing_id", "=", published.id).execute()).toHaveLength(1);

    await publishListing(ctx, owner.trader.id, withPhoto.id); // network retry does not duplicate work
    expect(await ctx.db.selectFrom("valuation_jobs").select("id").where("listing_id", "=", published.id).execute()).toHaveLength(1);
    expect((await ownerView(ctx, published)).estimateStatus).toBe("pending");
    ctx.db.destroy();
  });

  it("blocks known prohibited item text before it becomes public", async () => {
    const ctx = await makeCtx();
    const owner = await trader(ctx, "Dee");
    const listing = await draftWithPhoto(ctx, owner.trader.id, "Ammunition collection");

    await expect(publishListing(ctx, owner.trader.id, listing.id)).rejects.toMatchObject({ code: "prohibited_item" });
    expect((await ctx.db.selectFrom("listings").select("status").where("id", "=", listing.id).executeTakeFirstOrThrow()).status).toBe("draft");
    expect(await ctx.db.selectFrom("valuation_jobs").select("id").where("listing_id", "=", listing.id).execute()).toHaveLength(0);
    await ctx.db.destroy();
  });

  it("keeps the listing published when the estimator cannot assess it without video", async () => {
    const ctx = await makeCtx();
    const owner = await trader(ctx, "Bo");
    const listing = await draftWithPhoto(ctx, owner.trader.id, "Camera [needs-info]");
    await publishListing(ctx, owner.trader.id, listing.id);
    await drainJobs(ctx);

    const fresh = await ctx.db.selectFrom("listings").selectAll().where("id", "=", listing.id).executeTakeFirstOrThrow();
    expect(fresh.status).toBe("published");
    expect(fresh.value_low).toBeNull();
    expect((await ownerView(ctx, fresh)).estimateStatus).toBe("unavailable");
    ctx.db.destroy();
  });

  it("attaches a successful estimate without changing the published state", async () => {
    const estimate: ValuationResult = {
      status: "ok", estimatedValue: { low: 70, high: 90, currency: "EUR" }, confidence: "medium",
      reasoning: "Estimate based on the listing photos.", detectedDefects: [], mismatches: [], model: "fixture", createdAt: new Date().toISOString(),
    };
    const provider: ValuationProvider = { async valuate() { return estimate; } };
    const ctx = await makeCtx({ provider });
    const owner = await trader(ctx, "Cy");
    const listing = await draftWithPhoto(ctx, owner.trader.id);
    await publishListing(ctx, owner.trader.id, listing.id);
    await drainJobs(ctx);

    const fresh = await ctx.db.selectFrom("listings").selectAll().where("id", "=", listing.id).executeTakeFirstOrThrow();
    expect(fresh.status).toBe("published");
    expect(fresh.value_low).toBe(70);
    expect((await ownerView(ctx, fresh)).estimateStatus).toBe("ready");
    ctx.db.destroy();
  });

  it("hides a listing rejected by the safety result and preserves the reason for its owner", async () => {
    const ctx = await makeCtx();
    const owner = await trader(ctx, "Eli");
    const listing = await draftWithPhoto(ctx, owner.trader.id, "Camera [reject]");
    await publishListing(ctx, owner.trader.id, listing.id);
    await drainJobs(ctx);

    const fresh = await ctx.db.selectFrom("listings").selectAll().where("id", "=", listing.id).executeTakeFirstOrThrow();
    expect(fresh.status).toBe("rejected");
    expect((await ownerView(ctx, fresh)).valuation?.rejectionReason).toContain("cannot be listed");
    await expect(viewListing(ctx, "another-trader", listing.id)).rejects.toMatchObject({ status: 404 });
    await ctx.db.destroy();
  });
});
