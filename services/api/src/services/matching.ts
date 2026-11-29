import type { AppContext } from "../context";
import { findOptionsForTrader, generateAllOptions } from "../matching/engine";
import type { MatchGraph, MatchNode, SearchResult } from "../matching/types";
import { compareOptions } from "../matching/engine";
import { iso, withTx } from "../context";
import { cancelOpenOffers } from "./offers";
import type { Option } from "../matching/types";
import type { Wants } from "./preferences";
import { unsafeParticipants } from "./trust-policy";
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
    .where((eb) => eb.not(eb.exists(eb.selectFrom("trader_safety").select("trader_id").whereRef("trader_id", "=", "listings.owner_id").where("status", "!=", "active"))))
    .where((eb) => eb.not(eb.exists(eb.selectFrom("listing_moderation").select("listing_id").whereRef("listing_id", "=", "listings.id").where("hidden", "=", 1))))
    .where((eb) => eb.not(eb.exists(eb.selectFrom("valuation_jobs").select("valuation_jobs.id").whereRef("valuation_jobs.listing_id", "=", "listings.id").whereRef("valuation_jobs.listing_version", "=", "listings.version").where("valuation_jobs.status", "in", ["queued", "running"]))))
    .orderBy("id")
    .execute();
  const prefs = await ctx.db.selectFrom("trader_preferences").selectAll().execute();
  const cooled = new Set(prefs.filter((p) => p.cooldown_until && p.cooldown_until > iso(ctx)).map((p) => p.trader_id));
  const pilot = ctx.config.custodyPilot;
  const nodes: MatchNode[] = rows
    .filter((r) => !busy.has(r.owner_id) && !cooled.has(r.owner_id) && !!pilot && ctx.config.adminTraderIds.length > 0 && (pilot.traderIds.length === 0 || pilot.traderIds.includes(r.owner_id)))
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
  for (const p of prefs) if (p.wants_json) for (const n of nodes) if (n.ownerId === p.trader_id) likes.set(n.id, (JSON.parse(p.wants_json) as Wants).likes);
  const declined = await ctx.db.selectFrom("offers").select("signature").where("status", "=", "declined").execute();
  return { nodes, likes, declinedSignatures: new Set(declined.map((row) => row.signature)) };
}

/** Ranked options for a trader, computed now. Nothing is persisted. */
export async function previewOptions(ctx: AppContext, traderId: string): Promise<SearchResult> {
  const result = findOptionsForTrader(await loadGraph(ctx), traderId, { ...ctx.config.match, minCycleLength: 3, maxCycleLength: Math.min(5, ctx.config.match.maxCycleLength) });
  result.options = await safeOptions(ctx, result.options);
  result.totalFound = result.options.length;
  return result;
}

/** Choose a disjoint global assignment. Maximize represented traders, then prefer three-person loops.
 * Search is bounded by the same deterministic work budget as graph discovery; greedy gives a valid fallback. */
export function selectAssignment(options: Option[], budget = 200_000): Option[] {
  const sorted = [...options].sort(compareOptions(null));
  // An iterative greedy slate is always available, including on oversized connected markets.
  const used = new Set<string>();
  let best = sorted.filter((o) => {
    if (o.participantIds.some((id) => used.has(id))) return false;
    o.participantIds.forEach((id) => used.add(id)); return true;
  });
  if (sorted.length > 200) return best;
  let bestSize = best.reduce((n, o) => n + o.size, 0);
  let bestPenalty = best.reduce((n, o) => n + o.size - 3, 0);
  used.clear();
  const suffixCounts = sorted.map((_, i) => new Set(sorted.slice(i).flatMap((o) => o.participantIds)).size);
  const current: Option[] = [];
  const visit = (i: number, size: number, penalty: number) => {
    if (--budget < 0) return;
    if (size > bestSize || (size === bestSize && penalty < bestPenalty)) { best = [...current]; bestSize = size; bestPenalty = penalty; }
    if (i >= sorted.length || size + suffixCounts[i]! < bestSize) return;
    const o = sorted[i]!;
    if (o.participantIds.every((id) => !used.has(id))) {
      o.participantIds.forEach((id) => used.add(id)); current.push(o);
      visit(i + 1, size + o.size, penalty + (o.size - 3));
      current.pop(); o.participantIds.forEach((id) => used.delete(id));
    }
    visit(i + 1, size, penalty);
  };
  visit(0, 0, 0);
  return best;
}

/** Trader refresh uses the same global assignment; it cannot grab a second overlapping option. */
export async function runForTrader(ctx: AppContext, _traderId: string): Promise<string[]> { return runGlobal(ctx); }

/** Reconcile historical overlapping rows before proposing anything. Accepted offers win ties. */
async function reconcileOpen(ctx: AppContext): Promise<void> {
  await withTx(ctx, async (tx) => {
    await tx.trx.updateTable("offers").set({ updated_at: iso(ctx) }).where("id", "=", "__matching_lock__").execute();
    const rows = await tx.trx.selectFrom("offers").selectAll().where("status", "=", "open").orderBy("created_at").orderBy("id").execute();
    const ps = await tx.trx.selectFrom("offer_participants").selectAll().where("offer_id", "in", rows.length ? rows.map((o) => o.id) : ["none"]).execute();
    const rank = (id: string) => ps.filter((p) => p.offer_id === id && p.decision === "accepted").length;
    rows.sort((a, b) => rank(b.id) - rank(a.id) || a.size - b.size);
    const eligibleItems = await tx.trx.selectFrom("listings").select("id").where("status", "=", "published").where((eb) => eb.not(eb.exists(eb.selectFrom("valuation_jobs").select("valuation_jobs.id").whereRef("valuation_jobs.listing_id", "=", "listings.id").whereRef("valuation_jobs.listing_version", "=", "listings.version").where("valuation_jobs.status", "in", ["queued", "running"])))) .execute();
    const ready = new Set(eligibleItems.map((l) => l.id));
    const prefs = await tx.trx.selectFrom("trader_preferences").select(["trader_id", "cooldown_until"]).execute();
    const cooled = new Set(prefs.filter((p) => p.cooldown_until && p.cooldown_until > iso(ctx)).map((p) => p.trader_id));
    const usedItems = new Set<string>(), usedPeople = new Set<string>();
    for (const row of rows) {
      const participants = ps.filter((p) => p.offer_id === row.id);
      const pilot = ctx.config.custodyPilot;
      const eligible = !!pilot && ctx.config.adminTraderIds.length > 0 && (pilot.traderIds.length === 0 || participants.every((p) => pilot.traderIds.includes(p.trader_id)));
      const hidden = await tx.trx.selectFrom("listing_moderation").select("listing_id").where("listing_id", "in", participants.map((p) => p.give_listing_id)).where("hidden", "=", 1).executeTakeFirst();
      if (hidden || await unsafeParticipants(tx.trx, participants.map((p) => p.trader_id)) || !eligible || row.size < 3 || row.size > 5 || row.expires_at <= iso(ctx) || participants.some((p) => !ready.has(p.give_listing_id) || cooled.has(p.trader_id) || usedItems.has(p.give_listing_id) || usedPeople.has(p.trader_id))) {
        await cancelOpenOffers(tx, ctx, [row.id], "Superseded by a feasible exclusive courier assignment");
      } else for (const p of participants) { usedItems.add(p.give_listing_id); usedPeople.add(p.trader_id); }
    }
  });
}

const runs = new WeakMap<AppContext, Promise<string[]>>();
export function runGlobal(ctx: AppContext): Promise<string[]> {
  const existing = runs.get(ctx); if (existing) return existing;
  const run = (async () => {
    await reconcileOpen(ctx);
    const graph = await loadGraph(ctx);
    const open = await ctx.db.selectFrom("offer_participants").innerJoin("offers", "offers.id", "offer_participants.offer_id").select(["trader_id", "offer_id", "decision", "offers.signature"]).where("offers.status", "=", "open").execute();
    // An accepted invitation stays stable; untouched invitations can be reassigned as the market grows.
    const pinnedIds = new Set(open.filter((p) => p.decision === "accepted").map((p) => p.offer_id));
    const occupied = new Set(open.filter((p) => pinnedIds.has(p.offer_id)).map((p) => p.trader_id));
    graph.nodes = graph.nodes.filter((n) => !occupied.has(n.ownerId));
    const { options } = generateAllOptions(graph, { ...ctx.config.match, minCycleLength: 3, maxCycleLength: Math.min(5, ctx.config.match.maxCycleLength) });
    const selected = selectAssignment(await safeOptions(ctx, options), ctx.config.match.searchBudget);
    const signatures = new Set(selected.map((o) => o.signature));
    const superseded = [...new Set(open.filter((p) => !pinnedIds.has(p.offer_id) && !signatures.has(p.signature)).map((p) => p.offer_id))];
    if (superseded.length) await withTx(ctx, (tx) => cancelOpenOffers(tx, ctx, superseded, "A better exclusive courier assignment became available"));
    const created: string[] = [];
    for (const o of selected) { const id = await createOfferFromOption(ctx, o); if (id) created.push(id); }
    return created;
  })();
  runs.set(ctx, run);
  void run.finally(() => { if (runs.get(ctx) === run) runs.delete(ctx); }).catch(() => {});
  return run;
}

/** Coalesce a burst of committed changes; callers may await completion, failures retry on the sweep. */
const refreshes = new WeakMap<AppContext, Promise<void>>();
const dirty = new WeakSet<AppContext>();
export function refreshMarketplace(ctx: AppContext): Promise<void> {
  dirty.add(ctx);
  const pending = refreshes.get(ctx); if (pending) return pending;
  const task = (async () => {
    while (dirty.has(ctx)) {
      await new Promise<void>((resolve) => setTimeout(resolve, 25));
      dirty.delete(ctx);
      try {
        const running = runs.get(ctx);
        if (running) await running; // A sweep may already hold an older graph snapshot.
        await runGlobal(ctx);
      } catch (err) { console.error("match run failed", err instanceof Error ? err.message : err); }
    }
  })().finally(() => { refreshes.delete(ctx); });
  refreshes.set(ctx, task);
  return task;
}

async function safeOptions(ctx: AppContext, options: Option[]): Promise<Option[]> {
  const blocks = await ctx.db.selectFrom("trader_blocks").select(["blocker_id", "blocked_id"]).execute();
  return options.filter((o) => !blocks.some((b) => o.participantIds.includes(b.blocker_id) && o.participantIds.includes(b.blocked_id)));
}
