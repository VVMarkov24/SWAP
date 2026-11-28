/** Pure matching types. Nothing in `src/matching` touches the DB, the clock or randomness. */

export type ValueRange = { low: number; high: number; currency: string };

/**
 * How two item value ranges must relate for a trade edge to be allowed.
 *  - off:      no filter
 *  - overlap:  the ranges overlap
 *  - midpoint: relative midpoint gap |a-b| / max(a,b) <= tolerance
 *  - either:   overlap OR midpoint within tolerance
 */
export type ValueBandMode = "off" | "overlap" | "midpoint" | "either";
export type ValueBand = { mode: ValueBandMode; tolerance: number };

export type MatchConfig = {
  /** Longest cycle considered (2..5 in the product). */
  maxCycleLength: number;
  /** Cap on options returned per trader. */
  maxOptions: number;
  /** false: cycles of 3+ are only returned when the trader has no 2-cycle. true: always appended after the 2-cycles. */
  alwaysIncludeLonger: boolean;
  valueBand: ValueBand;
  /** Deterministic work limit (DFS edge visits) per search. Not a clock. */
  searchBudget: number;
};

export const defaultMatchConfig: MatchConfig = {
  maxCycleLength: 5,
  maxOptions: 20,
  alwaysIncludeLonger: false,
  valueBand: { mode: "either", tolerance: 0.35 },
  searchBudget: 200_000,
};

/** A published listing. `value` is an AI estimate range; absent when there is no estimate. */
export type MatchNode = { id: string; ownerId: string; value?: ValueRange | null };

export type MatchGraph = {
  nodes: readonly MatchNode[];
  /** listingId -> ranked liked listing ids (best first). Edge A -> B means A's owner would take B's item. */
  likes: ReadonlyMap<string, readonly string[]>;
  /** Cycles declined by a participant are ineligible for future proposals. */
  declinedSignatures?: ReadonlySet<string>;
};

/** One hop of item flow: `giverId` hands listing `listingId` to `receiverId`, who gives `receiverListingId` onward. */
export type Leg = {
  giverId: string;
  receiverId: string;
  listingId: string;
  receiverListingId: string;
  /** 0 = the receiver's first choice for what they offer. */
  receiverRank: number;
  /** Relative midpoint gap between the two items on this edge, or null without a comparable estimate. */
  valueGap: number | null;
};

export type Option = {
  /** Canonical identity: listing ids rotated to start at the smallest, joined by ">". */
  signature: string;
  size: number;
  /** Listing ids in cycle order; node i likes node i+1 (and the last likes the first). */
  nodeIds: string[];
  /** In item-flow order: legs[i].receiverId === legs[i+1].giverId. */
  legs: Leg[];
  participantIds: string[];
  /** Largest known gap across legs, or null when no leg has a comparable estimate. */
  maxValueGap: number | null;
  /** Legs without a comparable estimate. These options rank behind fully estimated ones. */
  unestimatedLegs: number;
};

export type SearchResult = {
  options: Option[];
  /** Options found before the cap was applied. */
  totalFound: number;
  capped: boolean;
  /** The deterministic search budget ran out; results are valid but may be incomplete. */
  searchTruncated: boolean;
};
