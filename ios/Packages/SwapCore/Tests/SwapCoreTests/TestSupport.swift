import Foundation
@testable import SwapCore

/// Readable scenarios for the engine: people and things are referred to by name.
struct World {
    private(set) var people: [String: UUID] = [:]
    private(set) var things: [String: UUID] = [:]
    private(set) var offers: [UUID: UUID] = [:]
    private(set) var acceptable: [UUID: [UUID]] = [:]
    private var counter = 0

    private mutating func fresh() -> UUID {
        counter += 1
        return UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", counter))!
    }
    mutating func person(_ name: String) -> UUID {
        if let id = people[name] { return id }
        let id = fresh(); people[name] = id; return id
    }
    mutating func thing(_ name: String) -> UUID {
        if let id = things[name] { return id }
        let id = fresh(); things[name] = id; return id
    }
    /// `name` offers `has` and accepts `wants` (ranked, best first).
    mutating func add(_ name: String, has: String, wants: [String]) {
        let p = person(name)
        offers[p] = thing(has)
        acceptable[p] = wants.map { thing($0) }
    }
    func solve(maxCycleLength: Int = 5) -> [[Leg]] {
        MatchingEngine.solve(offers: offers, acceptable: acceptable, maxCycleLength: maxCycleLength)
    }
    func name(_ id: UUID) -> String { people.first { $0.value == id }!.key }
    func thingName(_ id: UUID) -> String { things.first { $0.value == id }!.key }
    /// person name -> thing name they receive
    func receipts(_ cycles: [[Leg]]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: cycles.flatMap { $0 }.map { (name($0.receiver), thingName($0.item)) })
    }
    func matchedNames(_ cycles: [[Leg]]) -> Set<String> { Set(cycles.flatMap { $0 }.map { name($0.receiver) }) }
}

/// Checks every rule an engine result must satisfy for the given input.
func validate(_ cycles: [[Leg]], offers: [UUID: UUID], acceptable: [UUID: [UUID]], maxCycleLength: Int) -> String? {
    var people = Set<UUID>(), items = Set<UUID>()
    for cycle in cycles {
        if cycle.count < 2 || cycle.count > maxCycleLength { return "cycle length \(cycle.count)" }
        for (i, leg) in cycle.enumerated() {
            let next = cycle[(i + 1) % cycle.count]
            if leg.receiver != next.giver { return "legs not chained" }
            if offers[leg.giver] != leg.item { return "giver does not own item" }
            if leg.giver == leg.receiver { return "self swap" }
            if !(acceptable[leg.receiver] ?? []).contains(leg.item) { return "item not acceptable to receiver" }
            if !people.insert(leg.receiver).inserted { return "participant in two cycles" }
            if !items.insert(leg.item).inserted { return "item allocated twice" }
        }
    }
    return nil
}

/// Objective value of a result: (participants matched, ranking satisfaction, number of cycles).
func score(_ cycles: [[Leg]], acceptable: [UUID: [UUID]]) -> (Int, Int, Int) {
    let longest = max(1, acceptable.values.map(\.count).max() ?? 1)
    var matched = 0, sat = 0
    for leg in cycles.flatMap({ $0 }) {
        matched += 1
        if let rank = acceptable[leg.receiver]?.firstIndex(of: leg.item) { sat += longest - rank }
    }
    return (matched, sat, cycles.count)
}

func isBetter(_ a: (Int, Int, Int), than b: (Int, Int, Int)) -> Bool {
    a.0 != b.0 ? a.0 > b.0 : (a.1 != b.1 ? a.1 > b.1 : a.2 > b.2)
}

/// Exhaustive reference solver for small instances (different code path from the engine).
func bruteForceBest(offers: [UUID: UUID], acceptable: [UUID: [UUID]], maxCycleLength: Int) -> (Int, Int, Int) {
    let people = offers.keys.sorted { $0.uuidString < $1.uuidString }
    let owner = Dictionary(uniqueKeysWithValues: offers.map { ($1, $0) })
    func accepts(_ a: UUID, _ b: UUID) -> Bool { a != b && (acceptable[a] ?? []).contains { owner[$0] == b } }
    func rank(_ a: UUID, _ b: UUID) -> Int { (acceptable[a] ?? []).firstIndex { owner[$0] == b }! }
    let longest = max(1, acceptable.values.map(\.count).max() ?? 1)

    // all simple cycles (as ordered lists) rooted at their smallest person
    var cycles: [(members: Set<UUID>, sat: Int)] = []
    func dfs(_ path: [UUID], _ sat: Int) {
        let last = path.last!, root = path[0]
        for next in people where accepts(last, next) {
            if next == root, path.count >= 2 {
                cycles.append((Set(path), sat + longest - rank(last, next)))
            } else if next.uuidString > root.uuidString, !path.contains(next), path.count < maxCycleLength {
                dfs(path + [next], sat + longest - rank(last, next))
            }
        }
    }
    for p in people { dfs([p], 0) }
    var best = (0, 0, 0)
    func pick(_ from: Int, _ used: Set<UUID>, _ acc: (Int, Int, Int)) {
        if isBetter(acc, than: best) { best = acc }
        for i in from..<cycles.count where cycles[i].members.isDisjoint(with: used) {
            pick(i + 1, used.union(cycles[i].members),
                 (acc.0 + cycles[i].members.count, acc.1 + cycles[i].sat, acc.2 + 1))
        }
    }
    pick(0, [], (0, 0, 0))
    return best
}

/// Tiny reproducible RNG for property tests.
func rng(_ seed: UInt64) -> SplitMix64 { SplitMix64(seed: seed &+ 0x1234_5678) }

func randomInstance(seed: UInt64, people n: Int, picks: Int, exact: Bool = false) -> (offers: [UUID: UUID], acceptable: [UUID: [UUID]]) {
    var g = rng(seed)
    func id(_ kind: Int, _ i: Int) -> UUID { UUID(uuidString: String(format: "%08d-0000-4000-8000-%012d", kind, i))! }
    let ids = (0..<n).map { id(1, $0) }
    var offers: [UUID: UUID] = [:]
    for (i, p) in ids.enumerated() { offers[p] = id(2, i) }
    var acceptable: [UUID: [UUID]] = [:]
    for (i, p) in ids.enumerated() {
        var list: [UUID] = []
        for _ in 0..<(exact ? picks : Int.random(in: 0...picks, using: &g)) {
            // occasionally an item nobody offers, occasionally own item: the engine must ignore both
            let roll = Int.random(in: 0..<20, using: &g)
            if roll == 0 { list.append(id(3, Int.random(in: 0..<5, using: &g))) }
            else if roll == 1 { list.append(id(2, i)) }
            else { list.append(id(2, Int.random(in: 0..<n, using: &g))) }
        }
        acceptable[p] = list
    }
    return (offers, acceptable)
}
