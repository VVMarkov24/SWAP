# Matching engine

`MatchingEngine` in [`ios/Packages/SwapCore`](../ios/Packages/SwapCore/Sources/SwapCore/MatchingEngine.swift) turns everyone's offers and picks into non-overlapping trade cycles.

## Model

- Each participant offers **one** item.
- Each participant lists the items they would genuinely accept, **ranked**.
- Build a directed graph: **A → B** when A accepts B's item (B's item would flow to A).
- A trade is a **simple cycle** in that graph of length **2 to 5**. The limit is shown in the UI.
- A result is a set of cycles that share **no participant and no item**.

## Objective

Among all valid sets of cycles, the engine picks the best one by comparing, in order:

1. **Most participants matched.**
2. **Best ranking satisfaction.** An item at rank *r* in a list scores *L − r*, where *L* is the longest list length, so first choices weigh most.
3. **Most cycles.** With the same number of people, more cycles means shorter ones, which are easier to hand over.

Any remaining ties are broken by participant ID order, so **the same input always gives the same output**.

## Algorithm

1. Split the graph into strongly connected components (Tarjan). A cycle can never cross components.
2. In each component, enumerate every simple cycle up to length 5, rooted at its smallest node.
3. Run an exact dynamic programme over (next vertex, used-set), with memoisation, to choose the best disjoint set of cycles.
4. **Budget, not a clock.** If a component would need more than 1M states (or has more than 64 people), the engine switches to a greedy packing and reports `usedFallback = true`. The result is still valid, but it might match fewer people. Because the limit is a state count rather than a time, results stay deterministic.

Cost, measured in a release build on a Mac: the app's community of about 15 people needs a few hundred states and finishes in microseconds. Dense random input with 30–40 people takes about 0.2–1.1 s at the budget.

## Store integration

`SwapStore.findSwaps()`:

- Runs the engine on **available** items and **confirmed** picks only.
- Skips anyone already in a live proposal, so no item is allocated twice.
- Excludes cycles that someone already declined (`solve(…excluding:)`).
- Creates `awaiting` proposals with an expiry time and a meeting spot.
- Returns a `MatchReport`: matched and unmatched participants, `directOnlyMatched` (how many people two-person swaps alone could have matched, which shows the value of longer loops), `maxCycleLength` and `usedFallback`.

## Worked example

| Person | Has | Wants |
|---|---|---|
| 1 | Square | Circle |
| 2 | Circle | Triangle |
| 3 | Triangle | Square |

No two-person swap exists, so `directOnlyMatched = 0`. The engine finds the single 3-cycle and matches all three people:

```
Person 1 ── Square ──▶ Person 3
Person 3 ── Triangle ▶ Person 2
Person 2 ── Circle ──▶ Person 1
```

## Tests

`MatchingEngineTests` covers:

- The brief's examples: the perfect 3-cycle, ten people in two 5-cycles, the partial Alex/Velin/Maria/Peter match, and no match.
- Competing claims on one item, which is allocated only once.
- The objective order: more people first, then better ranking, then shorter cycles.
- The length limit, the direct-swaps-only baseline, and that a declined cycle is excluded.
- Determinism under shuffled input, and ties broken by UUID.
- **Agreement with a brute-force solver** on random small instances.
- **No item allocated twice** across 200 random seeds.
- 40 people with several picks each stays fast.
- Pathologically dense input falls back to a valid packing, and the diagnostics report it.

Run them with:

```bash
make test-core
```
