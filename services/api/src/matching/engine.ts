import type { Leg, MatchConfig, MatchGraph, MatchNode, Option, SearchResult } from "./types";
import { compareValues } from "./value";

/**
 * Matching v2: ranked lists of trade options, not one global optimum.
 *
 * Graph: nodes are published listings. Edge A -> B exists when A's listing explicitly likes B's listing,
 * the owners differ, and the two value ranges are band-compatible (or either side has no estimate).
 * An option is a simple cycle over listings with pairwise distinct owners, length 2..maxCycleLength.
 *
 * Per trader:
 *   1. every 2-cycle through one of their listings, ranked;
 *   2. if there is none (or `alwaysIncludeLonger`), cycles of length 3..maxCycleLength, ranked, appended.
 * Ranking (see `compareOptions`): shorter loop, then fairer values, then the trader's own ranking of what they
 * receive, then listing id order. The result is capped at `maxOptions`.
 *
 * Deterministic: no clock, no randomness, no Map iteration order dependence.
 */

type Edge = { to: string; rank: number; gap: number | null };

const cmpStr = (a: string, b: string): number => (a < b ? -1 : a > b ? 1 : 0);
const gapKey = (g: number | null): number => (g === null ? 0 : Math.round(g * 1e6));

export function buildEdges(graph: MatchGraph, cfg: MatchConfig): Map<string, Edge[]> {
  const byId = new Map<string, MatchNode>();
  for (const n of graph.nodes) byId.set(n.id, n);
  const edges = new Map<string, Edge[]>();
  for (const n of byId.values()) {
    const out: Edge[] = [];
    const seen = new Set<string>();
    (graph.likes.get(n.id) ?? []).forEach((likedId, rank) => {
      const target = byId.get(likedId);
      if (!target || target.id === n.id || target.ownerId === n.ownerId || seen.has(target.id)) return;
      seen.add(target.id);
      const c = compareValues(n.value, target.value, cfg.valueBand);
      if (c.allowed) out.push({ to: target.id, rank, gap: c.gap });
    });
    out.sort((a, b) => cmpStr(a.to, b.to));
    edges.set(n.id, out);
  }
  return edges;
}

function makeOption(nodeIds: string[], cycleEdges: Edge[], owner: (id: string) => string): Option {
  const k = nodeIds.length;
  // Rotate so the smallest listing id comes first (canonical form).
  let start = 0;
  for (let i = 1; i < k; i++) if (cmpStr(nodeIds[i]!, nodeIds[start]!) < 0) start = i;
  const ids = [...nodeIds.slice(start), ...nodeIds.slice(0, start)];
  const es = [...cycleEdges.slice(start), ...cycleEdges.slice(0, start)];

  // Edge i: owner(ids[i]) receives ids[i+1] from owner(ids[i+1]). Item flow order is edge 0, k-1, k-2, ..., 1.
  const legOf = (i: number): Leg => {
    const nextId = ids[(i + 1) % k]!;
    const e = es[i]!;
    return {
      giverId: owner(nextId),
      receiverId: owner(ids[i]!),
      listingId: nextId,
      receiverListingId: ids[i]!,
      receiverRank: e.rank,
      valueGap: e.gap,
    };
  };
  const order = [0];
  for (let i = k - 1; i >= 1; i--) order.push(i);
  const legs = order.map(legOf);

  const known = es.map((e) => e.gap).filter((g): g is number => g !== null);
  return {
    signature: ids.join(">"),
    size: k,
    nodeIds: ids,
    legs,
    participantIds: ids.map(owner),
    maxValueGap: known.length ? Math.max(...known) : null,
    unestimatedLegs: es.length - known.length,
  };
}

/**
 * Ordering used everywhere options are shown to `viewerId`.
 * 1. shorter loop; 2. fully estimated before partly unestimated, then smaller max known value gap;
 * 3. better (lower) rank of the item the viewer receives; 4. listing id sequence.
 */
export function compareOptions(viewerId: string | null) {
  const rankFor = (o: Option): number => {
    if (viewerId === null) return 0;
    const leg = o.legs.find((l) => l.receiverId === viewerId);
    return leg ? leg.receiverRank : Number.MAX_SAFE_INTEGER;
  };
  return (a: Option, b: Option): number => {
    if (a.size !== b.size) return a.size - b.size;
    const ua = a.unestimatedLegs > 0 ? 1 : 0;
    const ub = b.unestimatedLegs > 0 ? 1 : 0;
    if (ua !== ub) return ua - ub;
    const ga = gapKey(a.maxValueGap);
    const gb = gapKey(b.maxValueGap);
    if (ga !== gb) return ga - gb;
    const ra = rankFor(a);
    const rb = rankFor(b);
    if (ra !== rb) return ra - rb;
    for (let i = 0; i < a.nodeIds.length; i++) {
      const c = cmpStr(a.nodeIds[i]!, b.nodeIds[i]!);
      if (c !== 0) return c;
    }
    return 0;
  };
}

/** All simple cycles through `startId` of length 2..maxLen, owners pairwise distinct. */
function cyclesThrough(
  startId: string,
  edges: Map<string, Edge[]>,
  owner: (id: string) => string,
  maxLen: number,
  declined: ReadonlySet<string> | undefined,
  budget: { left: number },
  out: Map<string, Option>,
): void {
  const path = [startId];
  const pathEdges: Edge[] = [];
  const onPath = new Set([startId]);
  const owners = new Set([owner(startId)]);

  const dfs = (v: string): void => {
    for (const e of edges.get(v) ?? []) {
      if (budget.left <= 0) return;
      budget.left--;
      if (e.to === startId) {
        if (path.length >= 2) {
          const opt = makeOption(path, [...pathEdges, e], owner);
          if (!declined?.has(opt.signature)) out.set(opt.signature, opt);
        }
      } else if (path.length < maxLen && !onPath.has(e.to) && !owners.has(owner(e.to))) {
        path.push(e.to);
        pathEdges.push(e);
        onPath.add(e.to);
        owners.add(owner(e.to));
        dfs(e.to);
        owners.delete(owner(e.to));
        onPath.delete(e.to);
        pathEdges.pop();
        path.pop();
      }
    }
  };
  dfs(startId);
}

/** Ranked options for one trader. See the module comment for the exact rules. */
export function findOptionsForTrader(graph: MatchGraph, traderId: string, cfg: MatchConfig): SearchResult {
  return findPreparedOptions(prepareSearch(graph, cfg), traderId, cfg);
}

function prepareSearch(graph: MatchGraph, cfg: MatchConfig) {
  const ownerOf = new Map(graph.nodes.map((n) => [n.id, n.ownerId]));
  const startsByTrader = new Map<string, string[]>();
  for (const { id, ownerId } of graph.nodes) {
    const starts = startsByTrader.get(ownerId) ?? [];
    starts.push(id);
    startsByTrader.set(ownerId, starts);
  }
  for (const starts of startsByTrader.values()) starts.sort(cmpStr);
  return { edges: buildEdges(graph, cfg), owner: (id: string) => ownerOf.get(id)!,
    startsByTrader, declined: graph.declinedSignatures };
}

function findPreparedOptions(search: ReturnType<typeof prepareSearch>, traderId: string, cfg: MatchConfig): SearchResult {
  const { edges, owner, startsByTrader, declined } = search;
  const starts = startsByTrader.get(traderId) ?? [];
  const budget = { left: cfg.searchBudget };
  const found = new Map<string, Option>();
  for (const id of starts) cyclesThrough(id, edges, owner, 2, declined, budget, found);

  if (cfg.maxCycleLength > 2 && (found.size === 0 || cfg.alwaysIncludeLonger)) {
    for (const id of starts) cyclesThrough(id, edges, owner, cfg.maxCycleLength, declined, budget, found);
  }
  const sorted = [...found.values()].sort(compareOptions(traderId));
  return {
    options: sorted.slice(0, cfg.maxOptions),
    totalFound: sorted.length,
    capped: sorted.length > cfg.maxOptions,
    searchTruncated: budget.left <= 0,
  };
}

/** Periodic/global pass: the union of every trader's ranked options, deduplicated by signature. */
export function generateAllOptions(graph: MatchGraph, cfg: MatchConfig): { options: Option[]; searchTruncated: boolean } {
  const search = prepareSearch(graph, cfg);
  const traders = [...search.startsByTrader.keys()].sort(cmpStr);
  const all = new Map<string, Option>();
  let truncated = false;
  for (const t of traders) {
    const r = findPreparedOptions(search, t, cfg);
    truncated ||= r.searchTruncated;
    for (const o of r.options) all.set(o.signature, o);
  }
  return { options: [...all.values()].sort(compareOptions(null)), searchTruncated: truncated };
}
