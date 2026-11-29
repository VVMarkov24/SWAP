import { describe, expect, it } from "vitest";
import { findOptionsForTrader, generateAllOptions } from "../src/matching/engine";
import { defaultMatchConfig, type MatchConfig, type MatchGraph, type MatchNode } from "../src/matching/types";
import { compareValues } from "../src/matching/value";

const cfg = (o: Partial<MatchConfig> = {}): MatchConfig => ({ ...defaultMatchConfig, minCycleLength: 2, ...o });
const node = (id: string, ownerId: string, v?: [number, number]): MatchNode => ({
  id,
  ownerId,
  value: v ? { low: v[0], high: v[1], currency: "EUR" } : null,
});
const graph = (nodes: MatchNode[], likes: Record<string, string[]>): MatchGraph => ({
  nodes,
  likes: new Map(Object.entries(likes)),
});
/** Listings a1..: owner A etc. Ids are 2 chars so order is easy to reason about. */
const sigs = (g: MatchGraph, t: string, c = cfg()) => findOptionsForTrader(g, t, c).options.map((o) => o.signature);

describe("matching v2", () => {
  it("finds a 2-cycle for both participants, with legs in flow order", () => {
    const g = graph([node("a1", "A"), node("b1", "B")], { a1: ["b1"], b1: ["a1"] });
    const [o] = findOptionsForTrader(g, "A", cfg()).options;
    expect(o!.signature).toBe("a1>b1");
    expect(sigs(g, "B")).toEqual(["a1>b1"]);
    expect(o!.legs.map((l) => [l.giverId, l.receiverId, l.listingId])).toEqual([["B", "A", "b1"], ["A", "B", "a1"]]);
    expect(o!.legs[0]!.receiverId).toBe(o!.legs[1]!.giverId);
  });

  it("never fabricates: a one-way like is not a match", () => {
    const g = graph([node("a1", "A"), node("b1", "B")], { a1: ["b1"] });
    expect(sigs(g, "A")).toEqual([]);
  });

  it("returns ALL 2-cycles for a trader, not just one", () => {
    const g = graph(
      [node("a1", "A"), node("b1", "B"), node("c1", "C"), node("d1", "D")],
      { a1: ["b1", "c1", "d1"], b1: ["a1"], c1: ["a1"], d1: ["a1"] },
    );
    expect(sigs(g, "A")).toEqual(["a1>b1", "a1>c1", "a1>d1"]);
  });

  it("searches three-person cycles even when a pair exists", () => {
    const loop = { a1: ["b1"], b1: ["c1"], c1: ["a1"] };
    const nodes = [node("a1", "A"), node("b1", "B"), node("c1", "C")];
    expect(sigs(graph(nodes, loop), "A")).toEqual(["a1>b1>c1"]);
    // Add a 2-cycle for A: the 3-cycle is hidden by default...
    const withTwo = graph([...nodes, node("d1", "D")], { ...loop, a1: ["b1", "d1"], d1: ["a1"] });
    expect(sigs(withTwo, "A")).toEqual(["a1>d1", "a1>b1>c1"]);
    // ...and appended after it when configured.
    expect(sigs(withTwo, "A", cfg({ alwaysIncludeLonger: true }))).toEqual(["a1>d1", "a1>b1>c1"]);
  });

  it("allows cycles up to length 5 and no longer", () => {
    const ring = (n: number) => {
      const ids = Array.from({ length: n }, (_, i) => `n${i}`);
      return graph(ids.map((id, i) => node(id, `P${i}`)), Object.fromEntries(ids.map((id, i) => [id, [ids[(i + 1) % n]!]])));
    };
    expect(findOptionsForTrader(ring(5), "P0", cfg()).options).toHaveLength(1);
    expect(findOptionsForTrader(ring(6), "P0", cfg()).options).toHaveLength(0);
  });

  it("a person appears once per cycle (same owner twice is not a cycle)", () => {
    const g = graph([node("a1", "A"), node("a2", "A"), node("b1", "B")], { a1: ["b1"], b1: ["a2"], a2: ["a1"] });
    expect(sigs(g, "A")).toEqual([]);
  });

  describe("value band", () => {
    const band = { mode: "either", tolerance: 0.35 } as const;
    it("overlapping ranges or midpoints within tolerance are compatible", () => {
      expect(compareValues({ low: 50, high: 100, currency: "EUR" }, { low: 90, high: 200, currency: "EUR" }, band).allowed).toBe(true);
      expect(compareValues({ low: 100, high: 110, currency: "EUR" }, { low: 130, high: 140, currency: "EUR" }, band).allowed).toBe(true); // mids 105/135, gap 22%
      expect(compareValues({ low: 10, high: 20, currency: "EUR" }, { low: 100, high: 120, currency: "EUR" }, band).allowed).toBe(false);
    });
    it("keeps explicit picks outside the band", () => {
      const g = graph([node("a1", "A", [10, 20]), node("b1", "B", [100, 120])], { a1: ["b1"], b1: ["a1"] });
      expect(sigs(g, "A")).toEqual(["a1>b1"]);
      expect(sigs(g, "A", cfg({ valueBand: { mode: "off", tolerance: 0 } }))).toEqual(["a1>b1"]);
    });
    it("listings without an estimate skip the filter but rank lower", () => {
      const g = graph(
        [node("a1", "A", [100, 120]), node("b1", "B"), node("c1", "C", [300, 320]), node("d1", "D", [105, 125])],
        { a1: ["b1", "c1", "d1"], b1: ["a1"], c1: ["a1"], d1: ["a1"] },
      );
      // c1 is far outside the band (dropped); d1 is estimated and close; b1 has no estimate -> last.
      expect(sigs(g, "A")).toEqual(["a1>d1", "a1>c1", "a1>b1"]);
    });
  });

  describe("ranking", () => {
    it("shorter loop first, then smaller max value gap, then receive rank, then id", () => {
      const g = graph(
        [node("a1", "A", [100, 100]), node("b1", "B", [130, 130]), node("c1", "C", [105, 105]), node("d1", "D", [105, 105]), node("e1", "E", [100, 100])],
        { a1: ["b1", "c1", "d1"], b1: ["a1"], c1: ["a1"], d1: ["a1"], e1: [] },
      );
      // c1 and d1: gap 5%, b1: gap 23%. c1 before d1 by rank (A ranks c1 above d1 here).
      expect(sigs(g, "A")).toEqual(["a1>c1", "a1>d1", "a1>b1"]);
      // Same gaps, A ranks d1 first: rank decides.
      const g2 = graph(g.nodes as MatchNode[], { ...Object.fromEntries(g.likes), a1: ["b1", "d1", "c1"] });
      expect(sigs(g2, "A")).toEqual(["a1>d1", "a1>c1", "a1>b1"]);
      // Same gaps, same rank impossible for one viewer; id order breaks ties across equal options.
      const tie = graph([node("a1", "A", [100, 100]), node("b1", "B", [100, 100]), node("c1", "C", [100, 100])], { a1: ["b1", "c1"], b1: ["a1"], c1: ["a1"] });
      expect(sigs(tie, "A")).toEqual(["a1>b1", "a1>c1"]); // rank 0 then 1
    });
    it("a 2-cycle beats a fairer 3-cycle when both are shown", () => {
      const g = graph(
        [node("a1", "A", [100, 100]), node("b1", "B", [100, 100]), node("c1", "C", [100, 100]), node("d1", "D", [130, 130])],
        { a1: ["b1", "d1"], b1: ["c1"], c1: ["a1"], d1: ["a1"] },
      );
      expect(sigs(g, "A", cfg({ alwaysIncludeLonger: true }))).toEqual(["a1>d1", "a1>b1>c1"]);
    });
  });

  it("caps the number of options", () => {
    const owners = ["B", "C", "D", "E"];
    const g = graph(
      [node("a1", "A"), ...owners.map((o) => node(o.toLowerCase() + "1", o))],
      { a1: owners.map((o) => o.toLowerCase() + "1"), ...Object.fromEntries(owners.map((o) => [o.toLowerCase() + "1", ["a1"]])) },
    );
    const r = findOptionsForTrader(g, "A", cfg({ maxOptions: 2 }));
    expect(r.options).toHaveLength(2);
    expect(r.totalFound).toBe(4);
    expect(r.capped).toBe(true);
  });

  it("is deterministic regardless of input order", () => {
    const nodes = [node("a1", "A", [100, 120]), node("b1", "B", [90, 130]), node("c1", "C", [100, 110]), node("d1", "D")];
    const likes = { a1: ["b1", "c1"], b1: ["c1", "a1"], c1: ["a1", "d1"], d1: ["b1"] };
    const base = JSON.stringify(generateAllOptions(graph(nodes, likes), cfg()));
    for (let i = 0; i < 10; i++) {
      const shuffled = [...nodes].sort(() => Math.random() - 0.5);
      const reorderedLikes = Object.fromEntries(Object.entries(likes).sort(() => Math.random() - 0.5));
      expect(JSON.stringify(generateAllOptions(graph(shuffled, reorderedLikes), cfg()))).toBe(base);
    }
  });

  it("the global pass is the deduplicated union over traders", () => {
    const g = graph([node("a1", "A"), node("b1", "B"), node("c1", "C")], { a1: ["b1"], b1: ["a1"], c1: [] });
    const { options } = generateAllOptions(g, cfg());
    expect(options.map((o) => o.signature)).toEqual(["a1>b1"]);
  });
});
