import type { ValueBand, ValueRange } from "./types";

const EPS = 1e-9;

export const midpoint = (r: ValueRange): number => (r.low + r.high) / 2;

export const rangesOverlap = (a: ValueRange, b: ValueRange): boolean => a.low <= b.high && b.low <= a.high;

/**
 * Relative midpoint gap |a-b| / max(a,b), in [0, 1].
 * null when the currencies differ (no honest comparison is possible).
 */
export function relativeGap(a: ValueRange, b: ValueRange): number | null {
  if (a.currency !== b.currency) return null;
  const ma = midpoint(a);
  const mb = midpoint(b);
  const hi = Math.max(ma, mb);
  if (hi <= 0) return 0;
  return Math.abs(ma - mb) / hi;
}

export type Compatibility = {
  allowed: boolean;
  /** null = unknown (a side has no estimate, or the currencies differ). Unknown edges are allowed but rank lower. */
  gap: number | null;
};

/** Is an edge between two items allowed, and how far apart are they? Symmetric. */
export function compareValues(
  a: ValueRange | null | undefined,
  b: ValueRange | null | undefined,
  band: ValueBand,
): Compatibility {
  if (!a || !b) return { allowed: true, gap: null };
  const gap = relativeGap(a, b);
  if (gap === null) return { allowed: true, gap: null };
  const overlap = rangesOverlap(a, b);
  const close = gap <= band.tolerance + EPS;
  switch (band.mode) {
    case "off":
      return { allowed: true, gap };
    case "overlap":
      return { allowed: overlap, gap };
    case "midpoint":
      return { allowed: close, gap };
    case "either":
      return { allowed: overlap || close, gap };
  }
}
