import Foundation

/// Exact trade-cycle solver.
///
/// Graph: participant A -> participant B when A accepts B's offered item (A would receive from B).
/// A trade is a simple cycle on that graph (length 2...maxCycleLength); a result is a vertex-disjoint
/// set of cycles. Objective, lexicographic:
///   1. most participants matched,
///   2. best ranking satisfaction (an item at rank r in a list of the longest length L scores L - r),
///   3. most cycles (for a fixed number of people, more cycles means shorter cycles).
/// Remaining ties are broken by participant UUID string order, so output is deterministic.
public enum MatchingEngine {

    /// Returns one `[Leg]` per trade cycle, in item-flow order (`legs[i].receiver == legs[i+1].giver`).
    /// Cycles are sorted by their smallest participant UUID string.
    public static func solve(offers: [UUID: UUID], acceptable: [UUID: [UUID]], maxCycleLength: Int = 5) -> [[Leg]] {
        solve(offers: offers, acceptable: acceptable, maxCycleLength: maxCycleLength, excluding: [])
    }

    /// Contract addition: same as `solve`, but never returns a cycle whose `signature` is in `excluding`
    /// (used to avoid re-proposing a cycle somebody already declined).
    public static func solve(offers: [UUID: UUID], acceptable: [UUID: [UUID]],
                             maxCycleLength: Int, excluding: Set<String>) -> [[Leg]] {
        solveWithDiagnostics(offers: offers, acceptable: acceptable, maxCycleLength: maxCycleLength,
                             excluding: excluding).cycles
    }

    /// Contract addition: like `solve(...excluding:)`, but also says whether the result is guaranteed optimal.
    /// `usedFallback == true` means the input was so dense that the exact search hit its state budget and a
    /// greedy packing was returned instead (still valid, possibly fewer people matched). Disclose it in the UI.
    public static func solveWithDiagnostics(offers: [UUID: UUID], acceptable: [UUID: [UUID]],
                                            maxCycleLength: Int, excluding: Set<String> = [])
        -> (cycles: [[Leg]], usedFallback: Bool) {
        solve(offers: offers, acceptable: acceptable, maxCycleLength: maxCycleLength,
              excluding: excluding, stateBudget: defaultStateBudget)
    }

    /// The exact search memoises (vertex, used-set) states. Measured in a release build on a Mac with uniformly
    /// random dense input (30-40 people, 4-12 picks each): about 135 MB peak memory per million states and
    /// roughly 0.2-1.1 s in total at this budget (the cycle enumeration costs time too). The app's
    /// community (about 15 people) needs a few hundred states and finishes in microseconds. Past the budget the
    /// search stops and a greedy packing is returned (`usedFallback`, which the UI should disclose); such
    /// dense input may match fewer people than the optimum. The budget, not a clock, bounds the work, so
    /// results stay deterministic. `findSwaps()` is synchronous, so for dense input it blocks the main actor
    /// for that long.
    static let defaultStateBudget = 1_000_000

    static func solve(offers: [UUID: UUID], acceptable: [UUID: [UUID]], maxCycleLength: Int,
                      excluding: Set<String>, stateBudget: Int) -> (cycles: [[Leg]], usedFallback: Bool) {
        guard maxCycleLength >= 2, offers.count >= 2 else { return ([], false) }

        // Stable participant order.
        let ids = offers.keys.sorted { $0.uuidString < $1.uuidString }
        var ownerOf: [UUID: Int] = [:]
        for (i, p) in ids.enumerated() {
            if let item = offers[p], ownerOf[item] == nil { ownerOf[item] = i }
        }
        let longestList = max(1, acceptable.values.map(\.count).max() ?? 1)

        // adj[i] = [(j, rank)]: i accepts j's item at that rank.
        var adj = [[(to: Int, rank: Int)]](repeating: [], count: ids.count)
        for (i, p) in ids.enumerated() {
            var seen = Set<Int>()
            for (rank, item) in (acceptable[p] ?? []).enumerated() {
                guard let j = ownerOf[item], j != i, seen.insert(j).inserted else { continue }
                adj[i].append((j, rank))
            }
            adj[i].sort { $0.to < $1.to }
        }

        var chosen: [[Int]] = []   // cycles as global index sequences, p_i accepts p_{i+1}'s item
        var usedFallback = false
        for component in stronglyConnectedComponents(adj) where component.count >= 2 {
            let nodes = component.sorted()
            let part = solveComponent(nodes: nodes, adj: adj, ids: ids, offers: offers,
                                      maxLen: maxCycleLength, longestList: longestList, excluding: excluding,
                                      stateBudget: stateBudget)
            chosen += part.cycles
            usedFallback = usedFallback || part.usedFallback
        }

        // Canonical output: sort cycles by smallest node (cycles start at their smallest node already).
        chosen.sort { $0[0] < $1[0] }
        return (chosen.map { legs(for: $0, ids: ids, offers: offers) }, usedFallback)
    }

    /// Order-independent identity of a cycle.
    public static func signature(of cycle: [Leg]) -> String {
        cycle.map { "\($0.giver.uuidString)>\($0.receiver.uuidString)>\($0.item.uuidString)" }
            .sorted().joined(separator: "|")
    }

    /// Best number of participants matched using two-person swaps only.
    public static func directOnlyMatched(offers: [UUID: UUID], acceptable: [UUID: [UUID]]) -> Int {
        solve(offers: offers, acceptable: acceptable, maxCycleLength: 2).reduce(0) { $0 + $1.count }
    }

    // MARK: - Internals

    private struct Cycle {
        var nodes: [Int]          // global indices, nodes[0] is the smallest
        var score: Int
        var mask: UInt64 = 0      // component-local bitmask (components of up to 64 nodes)
    }

    private static func legs(for cycle: [Int], ids: [UUID], offers: [UUID: UUID]) -> [Leg] {
        // p_i accepts p_{i+1}'s item, so the item flows p_{i+1} -> p_i. Emit in flow order:
        // receiver p_0, then p_{k-1}, p_{k-2}, ... so that legs[n].receiver == legs[n+1].giver.
        let k = cycle.count
        var order = [0]
        order += (1..<k).reversed()
        return order.map { i in
            let giver = ids[cycle[(i + 1) % k]]
            return Leg(giver: giver, receiver: ids[cycle[i]], item: offers[giver]!)
        }
    }

    private static func solveComponent(nodes: [Int], adj: [[(to: Int, rank: Int)]], ids: [UUID],
                                       offers: [UUID: UUID], maxLen: Int, longestList: Int,
                                       excluding: Set<String>, stateBudget: Int) -> (cycles: [[Int]], usedFallback: Bool) {
        let inComponent = Set(nodes)
        let local = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($1, $0) })
        let n = nodes.count

        // Enumerate every simple cycle once, rooted at its smallest node.
        var byRoot = [[Cycle]](repeating: [], count: n)
        for root in nodes {
            var path = [root]
            var onPath: Set<Int> = [root]
            var rankSum = 0
            func dfs(_ v: Int) {
                for edge in adj[v] where inComponent.contains(edge.to) {
                    if edge.to == root {
                        if path.count >= 2 {
                            let sat = rankSum + (longestList - edge.rank)
                            addCycle(path, sat)
                        }
                    } else if edge.to > root, path.count < maxLen, !onPath.contains(edge.to) {
                        path.append(edge.to); onPath.insert(edge.to)
                        rankSum += longestList - edge.rank
                        dfs(edge.to)
                        rankSum -= longestList - edge.rank
                        path.removeLast(); onPath.remove(edge.to)
                    }
                }
            }
            func addCycle(_ nodesInCycle: [Int], _ sat: Int) {
                if !excluding.isEmpty {
                    let sig = signature(of: legs(for: nodesInCycle, ids: ids, offers: offers))
                    if excluding.contains(sig) { return }
                }
                let score = (nodesInCycle.count << 40) + (sat << 8) + 1
                var c = Cycle(nodes: nodesInCycle, score: score)
                if n <= 64 { for v in nodesInCycle { c.mask |= 1 << UInt64(local[v]!) } }
                byRoot[local[root]!].append(c)
            }
            dfs(root)
        }
        // Deterministic order: best first, then by node sequence.
        for i in 0..<n {
            byRoot[i].sort { a, b in
                a.score != b.score ? a.score > b.score : a.nodes.lexicographicallyPrecedes(b.nodes)
            }
        }

        if n <= 64, let result = exact(byRoot: byRoot, n: n, budget: stateBudget) { return (result, false) }
        return (greedy(byRoot: byRoot), true)
    }

    /// Exact DP over (next vertex, used-set). Used bits below the vertex are irrelevant, so they are masked off.
    private static func exact(byRoot: [[Cycle]], n: Int, budget: Int) -> [[Int]]? {
        struct Key: Hashable { var i: Int; var used: UInt64 }
        var memo: [Key: (score: Int, pick: Int)] = [:]
        var aborted = false

        func best(_ i: Int, _ usedIn: UInt64) -> Int {
            if i >= n || aborted { return 0 }
            let used = usedIn & (~UInt64(0) << UInt64(i))
            if used & (1 << UInt64(i)) != 0 { return best(i + 1, used) }
            let key = Key(i: i, used: used)
            if let hit = memo[key] { return hit.score }
            var top = best(i + 1, used)
            var pick = -1
            for (idx, c) in byRoot[i].enumerated() where c.mask & used == 0 {
                let s = c.score + best(i + 1, used | c.mask)
                if s > top { top = s; pick = idx }
            }
            memo[key] = (top, pick)
            if memo.count > budget { aborted = true }
            return top
        }

        _ = best(0, 0)
        if memo.count > budget { return nil }   // search was cut off
        var result: [[Int]] = []
        var used: UInt64 = 0
        var i = 0
        while i < n {
            used &= ~UInt64(0) << UInt64(i)
            if used & (1 << UInt64(i)) == 0, let m = memo[Key(i: i, used: used)], m.pick >= 0 {
                let c = byRoot[i][m.pick]
                result.append(c.nodes)
                used |= c.mask
            }
            i += 1
        }
        return result
    }

    /// Fallback for components larger than 64 people or over the state budget (not reached by the app's sizes).
    private static func greedy(byRoot: [[Cycle]]) -> [[Int]] {
        let all = byRoot.flatMap { $0 }.sorted { a, b in
            a.score != b.score ? a.score > b.score : a.nodes.lexicographicallyPrecedes(b.nodes)
        }
        var used = Set<Int>()
        var result: [[Int]] = []
        for c in all where !c.nodes.contains(where: used.contains) {
            result.append(c.nodes)
            used.formUnion(c.nodes)
        }
        return result
    }

    /// Tarjan's algorithm (recursive; participant counts are small).
    private static func stronglyConnectedComponents(_ adj: [[(to: Int, rank: Int)]]) -> [[Int]] {
        let n = adj.count
        var index = 0
        var indices = [Int](repeating: -1, count: n)
        var low = [Int](repeating: 0, count: n)
        var onStack = [Bool](repeating: false, count: n)
        var stack: [Int] = []
        var out: [[Int]] = []

        func connect(_ v: Int) {
            indices[v] = index; low[v] = index; index += 1
            stack.append(v); onStack[v] = true
            for e in adj[v] {
                if indices[e.to] < 0 {
                    connect(e.to)
                    low[v] = min(low[v], low[e.to])
                } else if onStack[e.to] {
                    low[v] = min(low[v], indices[e.to])
                }
            }
            if low[v] == indices[v] {
                var comp: [Int] = []
                while let w = stack.popLast() {
                    onStack[w] = false
                    comp.append(w)
                    if w == v { break }
                }
                out.append(comp)
            }
        }
        for v in 0..<n where indices[v] < 0 { connect(v) }
        return out
    }
}
