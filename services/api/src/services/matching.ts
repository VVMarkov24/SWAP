import type { AppContext } from "../context";
import { findOptionsForTrader, generateAllOptions } from "../matching/engine";
import type { MatchGraph, MatchNode, SearchResult } from "../matching/types";
import { createOfferFromOption } from "./offers";

/**
 * Builds the matching graph from the database: published listings only, minus anyone whose offer is already
 * being handed over. Edges are explicit likes only (listing_wants); AI suggestions would still need the
 * trader's confirmation before landing there.
 */
export async function loadGraph(ctx: AppContext): Promise<MatchGraph> {
  const busy = new Set(
    (
      await ctx.db
        .selectFrom("offer_participants")
        .innerJoin("offers", "offers.id", "offer_participants.offer_id")
        .select("offer_participants.trader_id")
        .where("offers.status", "in", ["confirmed", "handover"])
        .execute()
    ).map((r) => r.trader_id),
  );
  const rows = await ctx.db
    .selectFrom("listings")
    .select(["id", "owner_id", "value_low", "value_high", "value_currency"])
    .where("status", "=", "published")
    .orderBy("id")
    .execute();
  const nodes: MatchNode[] = rows
    .filter((r) => !busy.has(r.owner_id))
    .map((r) => ({
      id: r.id,
      ownerId: r.owner_id,
      value:
        r.value_low !== null && r.value_high !== null && r.value_currency !== null
          ? { low: r.value_low, high: r.value_high, currency: r.value_currency }
          : null,
    }));
  const likes = new Map<string, string[]>();
  const wants = await ctx.db.selectFrom("listing_wants").select(["listing_id", "liked_listing_id"]).orderBy("listing_id").orderBy("rank").execute();
  for (const w of wants) (likes.get(w.listing_id) ?? likes.set(w.listing_id, []).get(w.listing_id)!).push(w.liked_listing_id);
  const declined = await ctx.db.selectFrom("offers").select("signature").where("status", "=", "declined").execute();
  return { nodes, likes, declinedSignatures: new Set(declined.map((row) => row.signature)) };
}

/** Ranked options for a trader, computed now. Nothing is persisted. */
export async function previewOptions(ctx: AppContext, traderId: string): Promise<SearchResult> {
  return findOptionsForTrader(await loadGraph(ctx), traderId, ctx.config.match);
}

/** Creates `open` offers for the trader's ranked options (idempotent). Returns the newly created offer ids. */
export async function runForTrader(ctx: AppContext, traderId: string): Promise<string[]> {
  const { options } = findOptionsForTrader(await loadGraph(ctx), traderId, ctx.config.match);
  const created: string[] = [];
  for (const o of options) {
    const id = await createOfferFromOption(ctx, o);
    if (id) created.push(id);
  }
  return created;
}

/** Global pass for every trader. Same rules, same idempotency. */
export async function runGlobal(ctx: AppContext): Promise<string[]> {
  const { options } = generateAllOptions(await loadGraph(ctx), ctx.config.match);
  const created: string[] = [];
  for (const o of options) {
    const id = await createOfferFromOption(ctx, o);
    if (id) created.push(id);
  }
  return created;
}

/** A committed marketplace change is valid even if a matching pass fails. The scheduler can retry it. */
export async function refreshMarketplace(ctx: AppContext): Promise<void> {
  try {
    await runGlobal(ctx);
  } catch (err) {
    console.error("match run failed", err instanceof Error ? err.message : err);
  }
}
