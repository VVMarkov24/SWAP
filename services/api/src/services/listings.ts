import type { ListingStatus, ValuationResult } from "@swap/contracts";
import { hardBlockReason } from "@swap/verifier/src/safety";
import type { AppContext, Tx } from "../context";
import { iso, newId, withTx } from "../context";
import { conflict, notFound, unprocessable } from "../errors";
import type { MediaTable } from "../db/types";
import type { CreateListingInput, PatchListingInput } from "../schemas";
import { estimateStatuses, loadMedia, ownerView, parseDefects, publicView, type ListingRow } from "./listing-views";
import { refreshMarketplace } from "./matching";
import { cancelOpenOffers, cancelOpenOffersTouching } from "./offers";
import { getTraders, toPublicTrader } from "./traders";
import { hiddenFrom, requireActive } from "./trust-policy";

/**
 * Listing state machine (owner actions in caps, system in lower case).
 *
 *   draft --SUBMIT--> submitted --job--> valuating --job--> awaiting_owner_approval | needs_more_info | rejected
 *   awaiting_owner_approval --APPROVE--> published        (the only way to publish)
 *   awaiting_owner_approval --REJECT--> draft
 *   draft | needs_more_info | awaiting_owner_approval | rejected --EDIT/UPLOAD--> draft
 *   any non-terminal --WITHDRAW--> withdrawn
 *   published --offer confirmed--> reserved --handover done--> swapped
 *   reserved --offer canceled--> published
 *
 * Every transition into `draft` increments `version`, so a valuation job for an older version can never
 * overwrite a newer edit.
 */
export const EDITABLE: ListingStatus[] = ["draft", "needs_more_info", "awaiting_owner_approval", "rejected"];
const WITHDRAWABLE: ListingStatus[] = ["draft", "submitted", "valuating", "needs_more_info", "awaiting_owner_approval", "rejected", "published"];
const WANTS_EDITABLE: ListingStatus[] = [...WITHDRAWABLE];

const n = (r: { numUpdatedRows: bigint } | undefined): number => Number(r?.numUpdatedRows ?? 0n);

export async function getListing(ctx: AppContext, id: string): Promise<ListingRow | undefined> {
  return ctx.db.selectFrom("listings").selectAll().where("id", "=", id).executeTakeFirst();
}

/** The caller's own listing, or 404 (another trader's listing is indistinguishable from a missing one). */
export async function getOwned(ctx: AppContext, ownerId: string, id: string): Promise<ListingRow> {
  const row = await getListing(ctx, id);
  if (!row || row.owner_id !== ownerId) throw notFound("Listing");
  return row;
}

export async function createListing(ctx: AppContext, ownerId: string, input: CreateListingInput): Promise<ListingRow> {
  const now = iso(ctx);
  const row: ListingRow = {
    id: newId(),
    owner_id: ownerId,
    status: "draft",
    version: 1,
    title: input.title,
    category: input.category,
    description: input.description,
    brand: input.brand ?? null,
    model: input.model ?? null,
    purchase_price_amount: input.purchasePrice?.amount ?? null,
    purchase_price_currency: input.purchasePrice?.currency ?? null,
    purchase_date: input.purchaseDate ?? null,
    usage_months: input.usageMonths ?? null,
    declared_defects: JSON.stringify(input.declaredDefects),
    locale: input.locale ?? null,
    market_country: input.marketCountry ?? null,
    want_text: "",
    published_description: null,
    current_valuation_id: null,
    value_low: null,
    value_high: null,
    value_currency: null,
    value_confidence: null,
    created_at: now,
    updated_at: now,
    submitted_at: null,
    published_at: null,
  };
  await withTx(ctx, async ({ trx }) => {
    await trx.insertInto("listings").values(row).execute();
    await requireActive(trx, ownerId);
  });
  return row;
}

/**
 * Moves an editable listing back to `draft` with a new version. A conditional UPDATE, so it doubles as the
 * transaction's first write. Throws 404/409 when the listing is not the owner's or not editable.
 */
async function touchEditable(tx: Tx, ctx: AppContext, ownerId: string, id: string, extra: Partial<ListingRow> = {}): Promise<void> {
  const r = await tx.trx
    .updateTable("listings")
    .set((eb) => ({ ...extra, status: "draft" as const, version: eb("version", "+", 1), updated_at: iso(ctx) }))
    .where("id", "=", id)
    .where("owner_id", "=", ownerId)
    .where("status", "in", EDITABLE)
    .executeTakeFirst();
  if (n(r) === 1) return;
  const cur = await tx.trx.selectFrom("listings").select(["owner_id", "status"]).where("id", "=", id).executeTakeFirst();
  if (!cur || cur.owner_id !== ownerId) throw notFound("Listing");
  throw conflict("listing_not_editable", `A listing in status "${cur.status}" cannot be edited. Withdraw it, or wait for the current step to finish.`, { status: cur.status });
}

export async function updateListing(ctx: AppContext, ownerId: string, id: string, patch: PatchListingInput): Promise<ListingRow> {
  const set: Partial<ListingRow> = {};
  if (patch.title !== undefined) set.title = patch.title;
  if (patch.category !== undefined) set.category = patch.category;
  if (patch.description !== undefined) set.description = patch.description;
  if (patch.brand !== undefined) set.brand = patch.brand;
  if (patch.model !== undefined) set.model = patch.model;
  if (patch.purchasePrice !== undefined) {
    set.purchase_price_amount = patch.purchasePrice?.amount ?? null;
    set.purchase_price_currency = patch.purchasePrice?.currency ?? null;
  }
  if (patch.purchaseDate !== undefined) set.purchase_date = patch.purchaseDate;
  if (patch.usageMonths !== undefined) set.usage_months = patch.usageMonths;
  if (patch.declaredDefects !== undefined) set.declared_defects = JSON.stringify(patch.declaredDefects);
  if (patch.locale !== undefined) set.locale = patch.locale;
  if (patch.marketCountry !== undefined) set.market_country = patch.marketCountry;
  await withTx(ctx, (tx) => touchEditable(tx, ctx, ownerId, id, set));
  return (await getListing(ctx, id))!;
}

/** Registers an uploaded file. Enforces per-listing caps and moves the listing back to `draft`. */
export async function registerMedia(
  ctx: AppContext,
  ownerId: string,
  listingId: string,
  m: Omit<MediaTable, "listing_id" | "created_at">,
): Promise<MediaTable> {
  const caps = { photo: ctx.config.upload.maxPhotos, video: ctx.config.upload.maxVideos, video_frame: ctx.config.upload.maxFrames };
  return withTx(ctx, async (tx) => {
    await touchEditable(tx, ctx, ownerId, listingId);
    const count = await tx.trx
      .selectFrom("media")
      .select((eb) => eb.fn.countAll<number>().as("c"))
      .where("listing_id", "=", listingId)
      .where("kind", "=", m.kind)
      .executeTakeFirstOrThrow();
    if (Number(count.c) >= caps[m.kind]) {
      throw unprocessable("media_limit", `This listing already has the maximum number of ${m.kind} files (${caps[m.kind]}).`);
    }
    if (m.source_video_id) {
      const src = await tx.trx.selectFrom("media").select("id").where("id", "=", m.source_video_id).where("listing_id", "=", listingId).where("kind", "=", "video").executeTakeFirst();
      if (!src) throw unprocessable("unknown_source_video", "sourceVideoId must be a video already uploaded to this listing.");
    }
    const row: MediaTable = { ...m, listing_id: listingId, created_at: iso(ctx) };
    await tx.trx.insertInto("media").values(row).execute();
    return row;
  });
}

export async function deleteMedia(ctx: AppContext, ownerId: string, listingId: string, mediaId: string): Promise<string[]> {
  return withTx(ctx, async (tx) => {
    await touchEditable(tx, ctx, ownerId, listingId);
    const deleted = await tx.trx.deleteFrom("media")
      .where("listing_id", "=", listingId)
      .where((eb) => eb.or([eb("id", "=", mediaId), eb("source_video_id", "=", mediaId)]))
      .returning("path")
      .execute();
    if (deleted.length === 0) throw notFound("Media");
    return deleted.map((item) => item.path);
  });
}

/**
 * Queues a verification. Idempotent: submitting an already submitted/valuating listing returns it unchanged.
 * Live verification requires a video and a written description. The verifier assesses their quality.
 */
export async function submitListing(ctx: AppContext, ownerId: string, id: string): Promise<ListingRow> {
  await withTx(ctx, async (tx) => {
    const { trx } = tx;
    const now = iso(ctx);
    const r = await trx
      .updateTable("listings")
      .set({ status: "submitted", submitted_at: now, updated_at: now })
      .where("id", "=", id)
      .where("owner_id", "=", ownerId)
      .where("status", "=", "draft")
      .executeTakeFirst();
    if (n(r) === 0) {
      const cur = await trx.selectFrom("listings").select(["owner_id", "status"]).where("id", "=", id).executeTakeFirst();
      if (!cur || cur.owner_id !== ownerId) throw notFound("Listing");
      if (cur.status === "submitted" || cur.status === "valuating") return; // idempotent repeat
      throw conflict("invalid_state", `A listing in status "${cur.status}" cannot be submitted.`, { status: cur.status });
    }
    const listing = await trx.selectFrom("listings").select(["version", "description"]).where("id", "=", id).executeTakeFirstOrThrow();
    const media = await trx.selectFrom("media").select("kind").where("listing_id", "=", id).execute();
    if (ctx.config.valuationProvider === "verifier") {
      if (!listing.description.trim()) {
        throw unprocessable("description_required", "Describe the item and mention how long you used it and any defects.");
      }
      if (!media.some((item) => item.kind === "video")) {
        throw unprocessable("video_required", "Upload a video showing the item, its condition and any defects before submitting.");
      }
    } else if (media.length === 0) {
      throw unprocessable("media_required", "Upload at least one photo or video before submitting.");
    }
    await trx
      .insertInto("valuation_jobs")
      .values({
        id: newId(),
        listing_id: id,
        listing_version: listing.version,
        status: "queued",
        attempts: 0,
        run_after: now,
        last_error: null,
        created_at: now,
        updated_at: now,
      })
      .onConflict((oc) => oc.doNothing())
      .execute();
  });
  return (await getListing(ctx, id))!;
}

/** Publishes a listing with at least one photo and queues an informational estimate. */
export async function publishListing(ctx: AppContext, ownerId: string, id: string): Promise<ListingRow> {
  await withTx(ctx, async ({ trx }) => {
    // Acquire SQLite's write lock before reading so concurrent publishes/edits cannot use a stale snapshot.
    await trx.updateTable("listings").set((eb) => ({ version: eb.ref("version") }))
      .where("id", "=", id).where("owner_id", "=", ownerId).execute();
    const row = await trx.selectFrom("listings").selectAll().where("id", "=", id).executeTakeFirst();
    if (!row || row.owner_id !== ownerId) throw notFound("Listing");
    if (row.status === "published" || row.status === "reserved") return; // idempotent retry, even if a match was accepted meanwhile
    if (row.status !== "draft") {
      throw conflict("invalid_state", `A listing in status "${row.status}" cannot be published.`, { status: row.status });
    }
    const details = [row.title, row.description, row.brand, row.model, ...parseDefects(row).map((defect) => defect.description)]
      .filter(Boolean).join("\n");
    const prohibited = hardBlockReason(details);
    if (prohibited) throw unprocessable("prohibited_item", `Listings of ${prohibited} are not allowed on SWAP.`);
    const photo = await trx.selectFrom("media").select("id").where("listing_id", "=", id).where("kind", "=", "photo").executeTakeFirst();
    if (!photo) throw unprocessable("photo_required", "Upload at least one photo before publishing.");

    const now = iso(ctx);
    const changed = n(await trx.updateTable("listings")
      .set({ status: "published", published_at: now, updated_at: now })
      .where("id", "=", id)
      .where("owner_id", "=", ownerId)
      .where("status", "=", "draft")
      .where("version", "=", row.version)
      .executeTakeFirst());
    if (changed === 0) throw conflict("invalid_state", "The listing changed while it was being published. Reload and try again.");
    await trx.insertInto("valuation_jobs").values({
      id: newId(), listing_id: id, listing_version: row.version, status: "queued", attempts: 0,
      run_after: now, last_error: null, created_at: now, updated_at: now,
    }).onConflict((oc) => oc.doNothing()).execute();
  });
  await refreshMarketplace(ctx);
  return (await getListing(ctx, id))!;
}

/**
 * The owner approves the estimate and publishes. Only valid for the valuation of the listing's current
 * version. The published value band is frozen from that valuation.
 */
export async function approveListing(
  ctx: AppContext,
  ownerId: string,
  id: string,
  opts: { useSuggestedDescription: boolean; description?: string },
): Promise<ListingRow> {
  const row = await getOwned(ctx, ownerId, id);
  if (row.status !== "awaiting_owner_approval" || !row.current_valuation_id) {
    throw conflict("invalid_state", `Only a listing awaiting your approval can be approved (it is "${row.status}").`, { status: row.status });
  }
  const val = await ctx.db.selectFrom("valuations").selectAll().where("id", "=", row.current_valuation_id).executeTakeFirstOrThrow();
  const result = JSON.parse(val.result_json) as ValuationResult;
  if (val.listing_version !== row.version || result.status !== "ok" || !result.estimatedValue) {
    throw conflict("no_valid_estimate", "There is no current estimate to approve. Resubmit the listing.");
  }
  if (opts.useSuggestedDescription && !opts.description && !result.suggestedDescription) {
    throw unprocessable("no_suggested_description", "The verifier did not suggest a description for this listing.");
  }
  const published = opts.description ?? (opts.useSuggestedDescription ? result.suggestedDescription! : row.description);
  const now = iso(ctx);
  const r = await ctx.db
    .updateTable("listings")
    .set({
      status: "published",
      published_description: published,
      value_low: result.estimatedValue.low,
      value_high: result.estimatedValue.high,
      value_currency: result.estimatedValue.currency,
      value_confidence: result.confidence,
      published_at: now,
      updated_at: now,
    })
    .where("id", "=", id)
    .where("owner_id", "=", ownerId)
    .where("status", "=", "awaiting_owner_approval")
    .where("version", "=", row.version)
    .where("current_valuation_id", "=", row.current_valuation_id)
    .executeTakeFirst();
  if (n(r) === 0) throw conflict("invalid_state", "The listing changed while you were approving it. Reload and try again.");
  await refreshMarketplace(ctx);
  return (await getListing(ctx, id))!;
}

/** The owner declines the estimate: back to draft so it can be edited and resubmitted. */
export async function rejectEstimate(ctx: AppContext, ownerId: string, id: string): Promise<ListingRow> {
  const r = await ctx.db
    .updateTable("listings")
    .set((eb) => ({ status: "draft" as const, version: eb("version", "+", 1), updated_at: iso(ctx) }))
    .where("id", "=", id)
    .where("owner_id", "=", ownerId)
    .where("status", "=", "awaiting_owner_approval")
    .executeTakeFirst();
  if (n(r) === 0) {
    const row = await getOwned(ctx, ownerId, id);
    throw conflict("invalid_state", `Only a listing awaiting your approval can be rejected (it is "${row.status}").`, { status: row.status });
  }
  return (await getListing(ctx, id))!;
}

/** Takes the listing off the market and cancels every open offer that includes it. */
export async function withdrawListing(ctx: AppContext, ownerId: string, id: string): Promise<ListingRow> {
  await withTx(ctx, async (tx) => {
    const r = await tx.trx
      .updateTable("listings")
      .set({ status: "withdrawn", updated_at: iso(ctx) })
      .where("id", "=", id)
      .where("owner_id", "=", ownerId)
      .where("status", "in", WITHDRAWABLE)
      .executeTakeFirst();
    if (n(r) === 0) {
      const cur = await tx.trx.selectFrom("listings").select(["owner_id", "status"]).where("id", "=", id).executeTakeFirst();
      if (!cur || cur.owner_id !== ownerId) throw notFound("Listing");
      throw conflict("invalid_state", `A listing in status "${cur.status}" cannot be withdrawn. Cancel the swap first if it is reserved.`, { status: cur.status });
    }
    await cancelOpenOffersTouching(tx, ctx, { listingIds: [id] }, "The item was withdrawn by its owner");
  });
  await refreshMarketplace(ctx);
  return (await getListing(ctx, id))!;
}

// -------------------------------------------------------------------------------------------------------
// Wants
// -------------------------------------------------------------------------------------------------------

export async function getWants(ctx: AppContext, ownerId: string, id: string) {
  const row = await getOwned(ctx, ownerId, id);
  const likes = await ctx.db.selectFrom("listing_wants").select("liked_listing_id").where("listing_id", "=", id).orderBy("rank").execute();
  return { likes: likes.map((l) => l.liked_listing_id), request: row.want_text };
}

/**
 * Replaces the ranked likes for one of the caller's listings. New likes must be published listings of OTHER
 * traders. An existing pick can be retained while its item is unavailable. Open offers that relied on a like that was removed are canceled. Then the matcher refreshes options across the market.
 */
export async function setWants(ctx: AppContext, ownerId: string, id: string, input: { likes: string[]; request: string }) {
  const likes = input.likes;
  if (new Set(likes).size !== likes.length) throw unprocessable("duplicate_likes", "Each item can be liked once.");
  await withTx(ctx, async (tx) => {
    const { trx } = tx;
    const r = await trx
      .updateTable("listings")
      .set({ want_text: input.request, updated_at: iso(ctx) })
      .where("id", "=", id)
      .where("owner_id", "=", ownerId)
      .where("status", "in", WANTS_EDITABLE)
      .executeTakeFirst();
    if (n(r) === 0) {
      const cur = await trx.selectFrom("listings").select(["owner_id", "status"]).where("id", "=", id).executeTakeFirst();
      if (!cur || cur.owner_id !== ownerId) throw notFound("Listing");
      throw conflict("invalid_state", `Wants cannot be changed while the listing is "${cur.status}".`, { status: cur.status });
    }
    const previous = await trx.selectFrom("listing_wants").select("liked_listing_id").where("listing_id", "=", id).execute();
    const previousIds = new Set(previous.map(({ liked_listing_id }) => liked_listing_id));
    const added = likes.filter((liked) => !previousIds.has(liked));
    if (added.length) {
      const found = await trx.selectFrom("listings").select(["id", "owner_id"]).where("id", "in", added).where("status", "=", "published").execute();
      const ok = new Set(found.filter((f) => f.owner_id !== ownerId).map((f) => f.id));
      const bad = added.filter((l) => !ok.has(l));
      if (bad.length) {
        throw unprocessable("invalid_likes", "New picks must be published items that belong to other traders.", { unavailable: bad });
      }
    }
    await trx.deleteFrom("listing_wants").where("listing_id", "=", id).execute();
    if (likes.length) {
      await trx.insertInto("listing_wants").values(likes.map((liked, rank) => ({ listing_id: id, liked_listing_id: liked, rank }))).execute();
    }
    // Open offers where this listing is given and the received item is no longer liked.
    const stale = await trx
      .selectFrom("offer_participants")
      .innerJoin("offers", "offers.id", "offer_participants.offer_id")
      .select("offers.id")
      .where("offers.status", "=", "open")
      .where("offer_participants.give_listing_id", "=", id)
      .$if(likes.length > 0, (q) => q.where("offer_participants.receive_listing_id", "not in", likes))
      .execute();
    await cancelOpenOffers(tx, ctx, stale.map((s) => s.id).sort(), "A participant changed what they want");
    // Existing proposals keep their decisions when only the preference order changes.
    if (likes.length) {
      await trx.updateTable("offer_participants").set((eb) => ({
        receive_rank: eb.selectFrom("listing_wants").select("rank")
          .where("listing_id", "=", id)
          .whereRef("liked_listing_id", "=", "offer_participants.receive_listing_id"),
      }))
        .where("give_listing_id", "=", id)
        .where("offer_id", "in", trx.selectFrom("offers").select("id").where("status", "=", "open"))
        .execute();
    }
  });
  await refreshMarketplace(ctx);
  return getWants(ctx, ownerId, id);
}

// -------------------------------------------------------------------------------------------------------
// Reads
// -------------------------------------------------------------------------------------------------------

/** A listing as the viewer may see it: full for the owner, public for others only once published. */
export async function viewListing(ctx: AppContext, viewerId: string, id: string) {
  const row = await getListing(ctx, id);
  if (!row) throw notFound("Listing");
  if (row.owner_id === viewerId) return ownerView(ctx, row);
  if (row.status !== "published" || await hiddenFrom(ctx.db, viewerId, row.owner_id, id)) throw notFound("Listing");
  const [owner, media, statuses] = await Promise.all([getTraders(ctx, [row.owner_id]), loadMedia(ctx, [row.id]), estimateStatuses(ctx, [row])]);
  return publicView(row, toPublicTrader(owner.get(row.owner_id)!), media.get(row.id) ?? [], statuses.get(row.id));
}

export async function browseListings(
  ctx: AppContext,
  viewerId: string,
  q: { limit: number; cursor?: string; category?: string; q?: string },
) {
  let query = ctx.db
    .selectFrom("listings")
    .selectAll()
    .where("status", "=", "published")
    .where("owner_id", "!=", viewerId)
    .where((eb) => eb.not(eb.exists(eb.selectFrom("trader_safety").select("trader_id").whereRef("trader_id", "=", "listings.owner_id").where("status", "!=", "active"))))
    .where((eb) => eb.not(eb.exists(eb.selectFrom("listing_moderation").select("listing_id").whereRef("listing_id", "=", "listings.id").where("hidden", "=", 1))))
    .where((eb) => eb.not(eb.exists(eb.selectFrom("trader_blocks").select("blocker_id").where((b) => b.or([
      b.and([b("blocker_id", "=", viewerId), b("blocked_id", "=", b.ref("listings.owner_id"))]),
      b.and([b("blocked_id", "=", viewerId), b("blocker_id", "=", b.ref("listings.owner_id"))]),
    ])))))
    .orderBy("published_at", "desc")
    .orderBy("id", "desc")
    .limit(q.limit + 1);
  if (q.category) query = query.where("category", "=", q.category.toLowerCase());
  if (q.q) {
    const like = `%${q.q.replace(/[%_\\]/g, (c) => `\\${c}`)}%`;
    query = query.where((eb) => eb.or([eb("title", "like", like), eb("brand", "like", like), eb("model", "like", like)]));
  }
  if (q.cursor) {
    const [at, cid] = q.cursor.split("~");
    if (at && cid) {
      query = query.where((eb) => eb.or([eb("published_at", "<", at), eb.and([eb("published_at", "=", at), eb("id", "<", cid)])]));
    }
  }
  const rows = await query.execute();
  const page = rows.slice(0, q.limit);
  const [owners, media, statuses] = await Promise.all([
    getTraders(ctx, page.map((r) => r.owner_id)), loadMedia(ctx, page.map((r) => r.id)), estimateStatuses(ctx, page),
  ]);
  const last = page[page.length - 1];
  return {
    items: page.map((r) => publicView(r, toPublicTrader(owners.get(r.owner_id)!), media.get(r.id) ?? [], statuses.get(r.id))),
    nextCursor: rows.length > q.limit && last ? `${last.published_at}~${last.id}` : null,
  };
}

export async function myListings(ctx: AppContext, ownerId: string) {
  const rows = await ctx.db.selectFrom("listings").selectAll().where("owner_id", "=", ownerId).orderBy("created_at", "desc").orderBy("id").execute();
  return Promise.all(rows.map((r) => ownerView(ctx, r)));
}
