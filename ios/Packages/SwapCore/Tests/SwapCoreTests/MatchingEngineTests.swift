import Foundation
import Testing
@testable import SwapCore

@Suite("MatchingEngine")
struct MatchingEngineTests {

    // Brief section 4, Example A
    @Test func perfectThreeCycle() {
        var w = World()
        w.add("P1", has: "Square", wants: ["Circle"])
        w.add("P2", has: "Circle", wants: ["Triangle"])
        w.add("P3", has: "Triangle", wants: ["Square"])
        let cycles = w.solve()
        #expect(cycles.count == 1)
        #expect(cycles[0].count == 3)
        #expect(w.receipts(cycles) == ["P1": "Circle", "P2": "Triangle", "P3": "Square"])
        #expect(validate(cycles, offers: w.offers, acceptable: w.acceptable, maxCycleLength: 5) == nil)
    }

    // Brief section 4, Example B: two independent 5-cycles
    @Test func tenPeopleTwoFiveCycles() {
        var w = World()
        w.add("1", has: "Square", wants: ["Triangle"])
        w.add("2", has: "Circle", wants: ["Diamond"])
        w.add("3", has: "Triangle", wants: ["Star"])
        w.add("4", has: "Diamond", wants: ["Square"])
        w.add("5", has: "Star", wants: ["Circle"])
        w.add("6", has: "Heart", wants: ["Hexagon"])
        w.add("7", has: "Crescent", wants: ["Cross"])
        w.add("8", has: "Hexagon", wants: ["Oval"])
        w.add("9", has: "Cross", wants: ["Heart"])
        w.add("10", has: "Oval", wants: ["Crescent"])
        let cycles = w.solve()
        #expect(cycles.count == 2)
        #expect(cycles.allSatisfy { $0.count == 5 })
        #expect(w.receipts(cycles) == ["1": "Triangle", "2": "Diamond", "3": "Star", "4": "Square", "5": "Circle",
                                       "6": "Hexagon", "7": "Cross", "8": "Oval", "9": "Heart", "10": "Crescent"])
        #expect(validate(cycles, offers: w.offers, acceptable: w.acceptable, maxCycleLength: 5) == nil)
    }

    // Brief section 4, Example C: partial matching
    @Test func partialMatchingAlexVelinMariaPeter() {
        var w = World()
        w.add("Alex", has: "headphones", wants: ["keyboard", "speaker"])
        w.add("Velin", has: "keyboard", wants: ["camera"])
        w.add("Maria", has: "camera", wants: ["headphones"])
        w.add("Peter", has: "speaker", wants: ["camera"])
        let cycles = w.solve()
        #expect(cycles.count == 1)
        #expect(w.receipts(cycles) == ["Alex": "keyboard", "Velin": "camera", "Maria": "headphones"])
        #expect(!w.matchedNames(cycles).contains("Peter"))
    }

    // Brief section 4, Example D: nothing compatible
    @Test func noMatch() {
        var w = World()
        w.add("P1", has: "square", wants: ["triangle"])
        w.add("P2", has: "circle", wants: ["triangle"])
        w.add("P3", has: "triangle", wants: [])
        #expect(w.solve().isEmpty)
        #expect(MatchingEngine.solve(offers: [:], acceptable: [:]).isEmpty)
    }

    @Test func competingClaimsOnOneItemAllocateItOnce() {
        var w = World()
        w.add("A", has: "a", wants: ["c"])
        w.add("B", has: "b", wants: ["c"])
        w.add("C", has: "c", wants: ["a", "b"])
        let cycles = w.solve()
        #expect(cycles.count == 1)
        #expect(w.receipts(cycles)["C"] == "a")        // C ranks a first
        #expect(w.receipts(cycles)["A"] == "c")
        #expect(!w.matchedNames(cycles).contains("B"))
        #expect(validate(cycles, offers: w.offers, acceptable: w.acceptable, maxCycleLength: 5) == nil)
    }

    @Test func everyoneWantsTheSameUniqueItem() {
        var w = World()
        for n in ["A", "B", "C", "D"] { w.add(n, has: n.lowercased(), wants: ["prize"]) }
        w.add("Owner", has: "prize", wants: ["a", "b", "c", "d"])
        let cycles = w.solve()
        #expect(cycles.count == 1 && cycles[0].count == 2)
        #expect(w.receipts(cycles)["Owner"] == "a")
    }

    @Test func independentCyclesAreAllFound() {
        var w = World()
        w.add("A", has: "a", wants: ["b"])
        w.add("B", has: "b", wants: ["a"])
        w.add("C", has: "c", wants: ["d"])
        w.add("D", has: "d", wants: ["e"])
        w.add("E", has: "e", wants: ["c"])
        w.add("Loner", has: "x", wants: ["a"])
        let cycles = w.solve()
        #expect(cycles.map(\.count).sorted() == [2, 3])
        #expect(w.matchedNames(cycles) == ["A", "B", "C", "D", "E"])
    }

    @Test func prefersMoreParticipantsOverMoreCycles() {
        // {A,B} swap directly, but A is also needed in the 3-cycle A,C,D: 3 people beat 2.
        var w = World()
        w.add("A", has: "a", wants: ["b", "c"])
        w.add("B", has: "b", wants: ["a"])
        w.add("C", has: "c", wants: ["d"])
        w.add("D", has: "d", wants: ["a"])
        let cycles = w.solve()
        #expect(w.matchedNames(cycles) == ["A", "C", "D"])
    }

    @Test func prefersBetterRankingAtEqualCount() {
        var w = World()
        w.add("A", has: "a", wants: ["b", "c"])     // A prefers B's item
        w.add("B", has: "b", wants: ["a"])
        w.add("C", has: "c", wants: ["a"])
        let cycles = w.solve()
        #expect(w.matchedNames(cycles) == ["A", "B"])
    }

    @Test func prefersShorterCyclesAtEqualCountAndRanking() {
        // 4-cycle A>B>C>D and two swaps A<>C, B<>D; ranks are arranged so total satisfaction ties.
        var w = World()
        w.add("A", has: "a", wants: ["b", "c"])
        w.add("B", has: "b", wants: ["d", "c"])
        w.add("C", has: "c", wants: ["d", "a"])
        w.add("D", has: "d", wants: ["b", "a"])
        let cycles = w.solve()
        let tied = score(cycles, acceptable: w.acceptable)
        #expect(cycles.count == 2)
        #expect(cycles.allSatisfy { $0.count == 2 })
        #expect(tied.0 == 4)
        // sanity: the 4-cycle really has equal satisfaction
        let fourCycleSat = (2 - 0) + (2 - 1) + (2 - 0) + (2 - 1)
        #expect(tied.1 == fourCycleSat)
    }

    @Test func maxCycleLengthIsRespected() {
        var w = World()
        let names = ["A", "B", "C", "D", "E", "F"]
        for (i, n) in names.enumerated() {
            w.add(n, has: n.lowercased(), wants: [names[(i + 1) % 6].lowercased()])
        }
        #expect(w.solve(maxCycleLength: 5).isEmpty)
        #expect(w.solve(maxCycleLength: 6).first?.count == 6)
        #expect(w.solve(maxCycleLength: 2).isEmpty)
        #expect(MatchingEngine.directOnlyMatched(offers: w.offers, acceptable: w.acceptable) == 0)
    }

    @Test func directBaselineCountsOnlySwaps() {
        var w = World()
        w.add("A", has: "a", wants: ["b"]); w.add("B", has: "b", wants: ["a"])
        w.add("C", has: "c", wants: ["d"]); w.add("D", has: "d", wants: ["e"]); w.add("E", has: "e", wants: ["c"])
        #expect(MatchingEngine.directOnlyMatched(offers: w.offers, acceptable: w.acceptable) == 2)
        #expect(w.matchedNames(w.solve()).count == 5)
    }

    @Test func excludedCycleIsNotReturned() {
        var w = World()
        w.add("A", has: "a", wants: ["b"]); w.add("B", has: "b", wants: ["a"])
        let first = w.solve()
        #expect(first.count == 1)
        let blocked = Set(first.map(MatchingEngine.signature(of:)))
        let again = MatchingEngine.solve(offers: w.offers, acceptable: w.acceptable, maxCycleLength: 5, excluding: blocked)
        #expect(again.isEmpty)
    }

    @Test func deterministicRegardlessOfInputOrder() {
        let (offers, acceptable) = randomInstance(seed: 99, people: 24, picks: 4)
        let reference = MatchingEngine.solve(offers: offers, acceptable: acceptable)
        #expect(!reference.isEmpty)
        for round in 0..<20 {
            var g = rng(UInt64(round))
            var o: [UUID: UUID] = [:], a: [UUID: [UUID]] = [:]
            for k in offers.keys.shuffled(using: &g) { o[k] = offers[k] }
            for k in acceptable.keys.shuffled(using: &g) { a[k] = acceptable[k] }
            #expect(MatchingEngine.solve(offers: o, acceptable: a) == reference)
        }
    }

    @Test func tiesBreakByUUIDOrder() {
        // A<>B and A<>C score exactly the same (ranks are arranged to tie). The person with the
        // lower UUID string wins, whatever the names are.
        func run(first: String, second: String) -> Set<String> {
            var w = World()
            _ = w.person("A"); _ = w.person(first); _ = w.person(second)   // fixes UUID order
            w.add("A", has: "a", wants: ["b", "c"])
            w.add("B", has: "b", wants: ["decoy", "a"])
            w.add("C", has: "c", wants: ["a"])
            let cycles = w.solve()
            #expect(score(cycles, acceptable: w.acceptable).2 == 1)
            return w.matchedNames(cycles)
        }
        for _ in 0..<5 {
            #expect(run(first: "B", second: "C") == ["A", "B"])
            #expect(run(first: "C", second: "B") == ["A", "C"])
        }
    }

    @Test func matchesBruteForceOnRandomSmallInstances() {
        for seed in 0..<250 {
            var g = rng(UInt64(seed) &* 31)
            let n = Int.random(in: 2...8, using: &g)
            let maxLen = Int.random(in: 2...5, using: &g)
            let (offers, acceptable) = randomInstance(seed: UInt64(seed), people: n, picks: 4)
            let got = MatchingEngine.solve(offers: offers, acceptable: acceptable, maxCycleLength: maxLen)
            #expect(validate(got, offers: offers, acceptable: acceptable, maxCycleLength: maxLen) == nil, "seed \(seed)")
            let want = bruteForceBest(offers: offers, acceptable: acceptable, maxCycleLength: maxLen)
            let have = score(got, acceptable: acceptable)
            #expect(have == want, "seed \(seed): engine \(have) vs brute force \(want)")
        }
    }

    /// 200 random communities up to 40 people: result is always a valid, duplicate-free allocation.
    @Test func neverAllocatesAnItemTwiceOver200Seeds() {
        for seed in 0..<200 {
            var g = rng(UInt64(seed) &* 7919)
            let n = Int.random(in: 2...40, using: &g)
            let maxLen = Int.random(in: 2...5, using: &g)
            let (offers, acceptable) = randomInstance(seed: UInt64(seed) &+ 1000, people: n, picks: 4)
            let cycles = MatchingEngine.solve(offers: offers, acceptable: acceptable, maxCycleLength: maxLen)
            #expect(validate(cycles, offers: offers, acceptable: acceptable, maxCycleLength: maxLen) == nil, "seed \(seed)")
        }
    }

    @Test func fortyPeopleWithSeveralPicksStaysFast() {
        for picks in [3, 4] {   // 5 picks is exact too but takes ~13 s in a debug build
            let (offers, acceptable) = randomInstance(seed: UInt64(picks), people: 40, picks: picks, exact: true)
            let start = Date()
            let cycles = MatchingEngine.solve(offers: offers, acceptable: acceptable)
            let elapsed = Date().timeIntervalSince(start)
            #expect(validate(cycles, offers: offers, acceptable: acceptable, maxCycleLength: 5) == nil)
            #expect(elapsed < 20, "\(picks) picks took \(elapsed)s")
        }
    }

    @Test func pathologicallyDenseInputFallsBackToAValidPacking() {
        let (offers, acceptable) = randomInstance(seed: 5, people: 40, picks: 12, exact: true)
        let (cycles, usedFallback) = MatchingEngine.solve(offers: offers, acceptable: acceptable, maxCycleLength: 5,
                                                          excluding: [], stateBudget: 2_000)
        #expect(usedFallback)
        #expect(!cycles.isEmpty)
        #expect(validate(cycles, offers: offers, acceptable: acceptable, maxCycleLength: 5) == nil)
    }

    @Test func diagnosticsSayWhetherTheResultIsExact() {
        var w = World()
        w.add("A", has: "a", wants: ["b"]); w.add("B", has: "b", wants: ["a"])
        let r = MatchingEngine.solveWithDiagnostics(offers: w.offers, acceptable: w.acceptable, maxCycleLength: 5)
        #expect(r.cycles.count == 1 && !r.usedFallback)
        let (offers, acceptable) = randomInstance(seed: 5, people: 40, picks: 12, exact: true)
        let dense = MatchingEngine.solve(offers: offers, acceptable: acceptable, maxCycleLength: 5,
                                         excluding: [], stateBudget: 100)
        #expect(dense.usedFallback)
    }
}
