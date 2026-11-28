import Foundation
import Testing
#if canImport(AppKit)
import AppKit
#endif
@testable import SwapCore

/// Movable clock so tests control time.
@MainActor final class TestClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(_ s: TimeInterval) { now.addTimeInterval(s) }
}

@MainActor
func makeStore(seed: UInt64 = 1, clock: TestClock = TestClock(), persistence: URL? = nil,
               onboarded: Bool = true) -> (SwapStore, TestClock) {
    let store = SwapStore(persistence: persistence, clock: { clock.now }, seed: seed)
    if onboarded { store.onboard(name: "Velin", community: "Burgas Free University") }
    return (store, clock)
}

/// Backups the store made next to `url` (`<name>.bak-...`).
func backups(of url: URL) -> [URL] {
    let dir = url.deletingLastPathComponent()
    let prefix = url.lastPathComponent + ".bak-"
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    return names.filter { $0.hasPrefix(prefix) }.map { dir.appendingPathComponent($0) }
}

@MainActor
func offer(_ store: SwapStore, _ title: String = "Test item", category: ItemCategory = .tech) throws -> Item {
    try store.publish(Item(ownerID: store.me!.id, title: title, details: "Test", category: category,
                           condition: .good, defects: "None", handoverArea: "Lazur"))
    return store.myItem!
}

/// Ticks one second at a time so the simulated people act in their natural order.
@MainActor
func run(_ store: SwapStore, _ clock: TestClock, seconds: Int) {
    for _ in 0..<seconds { clock.advance(1); store.tick() }
}

/// Invariants that must hold in every reachable state.
@MainActor
func invariantViolation(_ store: SwapStore) -> String? {
    let live = store.proposals.filter(\.isLive)
    var people = Set<UUID>(), things = Set<UUID>()
    for p in live {
        for leg in p.legs {
            if !people.insert(leg.receiver).inserted { return "participant in two live proposals" }
            if !things.insert(leg.item).inserted { return "item in two live proposals" }
        }
        if p.size > SwapStore.maxCycleLength || p.size < 2 { return "bad size \(p.size)" }
    }
    for p in store.proposals {
        let states = p.legs.compactMap { store.item($0.item)?.availability }
        switch p.status {
        case .confirmed, .handover: if states.contains(where: { $0 != .reserved }) { return "confirmed item not reserved" }
        case .completed: if states.contains(where: { $0 != .swapped }) { return "completed item not swapped" }
        default: break
        }
    }
    for item in store.items where item.availability == .reserved {
        if !live.contains(where: { $0.itemIDs.contains(item.id) && $0.status != .awaiting }) { return "orphan reservation" }
    }
    for person in store.participants {
        if store.items.filter({ $0.ownerID == person.id && ($0.availability == .available || $0.availability == .reserved) }).count > 1 {
            return "participant offers two items"
        }
    }
    return nil
}

@MainActor
@Suite("SwapStore")
struct SwapStoreTests {

    // MARK: Seed

    @Test func seedIsFourteenVisiblyTestParticipantsWithRealisticItems() throws {
        let (store, _) = makeStore(onboarded: false)
        let tests = store.participants.filter(\.isTestParticipant)
        #expect(tests.count == 14)
        #expect(store.me == nil)
        #expect(store.items.count == 14)
        for p in tests {
            let mine = store.items.filter { $0.ownerID == p.id }
            #expect(mine.count == 1)
            #expect(mine[0].availability == .available)
            #expect(!mine[0].defects.isEmpty && !mine[0].details.isEmpty)
        }
        let areas = Set(store.items.map(\.handoverArea))
        #expect(areas == ["Lazur", "Center, Sea Garden entrance", "Burgas Free University library"])
        #expect(store.availableItems.count == 14)
    }

    @Test func seedSymbolsExistInSFSymbols() {
        #if canImport(AppKit)
        var names = Set(ItemCategory.allCases.map(\.symbol))
        let (store, _) = makeStore(onboarded: false)
        names.formUnion(store.items.map(\.symbol))
        names.formUnion(store.participants.map(\.avatarSymbol))
        for n in names.sorted() {
            #expect(NSImage(systemSymbolName: n, accessibilityDescription: nil) != nil, "missing symbol \(n)")
        }
        #endif
    }

    @Test func seededTestParticipantsAloneNeverFormACycle() {
        let (store, _) = makeStore(onboarded: false)
        var offers: [UUID: UUID] = [:]
        for i in store.items { offers[i.ownerID] = i.id }
        let acceptable = store.wants.mapValues(\.acceptable)
        #expect(MatchingEngine.solve(offers: offers, acceptable: acceptable).isEmpty)
        // and findSwaps agrees: nothing happens until the user takes part
        let report = store.findSwaps()
        #expect(report.proposals.isEmpty)
    }

    // MARK: Offering and wants

    @Test func onePersonOneActiveItem() throws {
        let (store, _) = makeStore()
        _ = try offer(store)
        #expect(throws: SwapError.alreadyOffering) { _ = try offer(store, "Second") }
        #expect(throws: SwapError.emptyTitle) { try store.publish(Item(ownerID: store.me!.id, title: "  ")) }
        let (fresh, _) = makeStore(onboarded: false)
        #expect(throws: SwapError.notOnboarded) { try fresh.publish(Item(ownerID: UUID(), title: "x")) }
    }

    @Test func wantsRankingAndPicksBehave() throws {
        let (store, _) = makeStore()
        let a = SeedID.item(1), b = SeedID.item(7), c = SeedID.item(8)
        store.setAcceptable(a, true); store.setAcceptable(b, true); store.setAcceptable(c, true)
        store.setAcceptable(a, true)   // duplicate ignored
        #expect(store.myWants.acceptable == [a, b, c])
        store.reorderAcceptable([c, a])
        #expect(store.myWants.acceptable == [c, a, b])
        store.setAcceptable(a, false)
        #expect(store.myWants.acceptable == [c, b])
        store.setRequest("desk setup"); store.setDealBreakers(["no cables"])
        #expect(store.myWants.request == "desk setup" && store.myWants.dealBreakers == ["no cables"])
    }

    @Test func updateEditsMyItemUntilItIsInAProposal() throws {
        let (store, _) = makeStore()
        var mine = try offer(store)
        mine.title = "Better title"
        try store.update(mine)
        #expect(store.myItem?.title == "Better title")
        store.setAcceptable(SeedID.item(1), true)
        let report = store.findSwaps()
        #expect(!report.proposals.isEmpty)
        #expect(throws: SwapError.itemLocked) { try store.update(mine) }
    }

    // MARK: Matching

    @Test func findSwapsBuildsARealProposalForMe() throws {
        let (store, clock) = makeStore()
        let mine = try offer(store)
        store.setAcceptable(SeedID.item(1), true)   // Martin's skateboard
        let report = store.findSwaps()
        let mineP = try #require(report.proposals.first { $0.involves(store.me!.id) })
        #expect(report.matched.contains(store.me!.id))
        #expect(mineP.size >= 3)
        #expect(mineP.status == .awaiting)
        #expect(mineP.expiresAt == mineP.createdAt.addingTimeInterval(600))
        #expect(mineP.createdAt == clock.now)
        #expect(["Lazur", "Center, Sea Garden entrance", "Burgas Free University library"].contains(mineP.meetingSpot))
        #expect(mineP.leg(givenBy: store.me!.id)?.item == mine.id)
        #expect(mineP.leg(receivedBy: store.me!.id)?.item != nil)
        for leg in mineP.legs {
            #expect(store.wants[leg.receiver]?.acceptable.contains(leg.item) == true)   // only along accepted edges
        }
        #expect(mineP.handoverCodes.count == mineP.size)
        #expect(mineP.handoverCodes.values.allSatisfy { $0.count == 4 && $0.allSatisfy(\.isNumber) })
        #expect(mineP.decisions.values.allSatisfy { $0 == .pending })
        #expect(store.myActiveProposal?.id == mineP.id)
        #expect(report.directOnlyMatched <= report.matched.count)
        #expect(report.maxCycleLength == 5)
        #expect(invariantViolation(store) == nil)
        // ask again: nothing new (everyone involved is busy)
        #expect(store.findSwaps().proposals.isEmpty)
    }

    @Test func noMatchIsHonest() throws {
        let (store, _) = makeStore()
        _ = try offer(store, "Face cream", category: .beauty)    // nobody in the seed likes beauty items
        store.setAcceptable(SeedID.item(12), true)               // everyone wants the camera, its owner wants nothing
        let report = store.findSwaps()
        #expect(report.proposals.isEmpty)
        #expect(report.matched.isEmpty)
        #expect(report.unmatched.contains(store.me!.id))
        #expect(store.myActiveProposal == nil)
        #expect(store.myItem?.availability == .available)
    }

    @Test func noOfferNoMatch() {
        let (store, _) = makeStore()
        store.setAcceptable(SeedID.item(1), true)
        let report = store.findSwaps()
        #expect(report.proposals.isEmpty)
        #expect(!report.unmatched.contains(store.me!.id))
    }

    @Test func differentOffersGiveDifferentOutcomes() throws {
        // Tech offer + skateboard: a loop exists. Same pick, an offer nobody wants: none.
        let (a, _) = makeStore()
        _ = try offer(a, "Mouse", category: .tech)
        a.setAcceptable(SeedID.item(1), true)
        #expect(!a.findSwaps().proposals.isEmpty)
        let (b, _) = makeStore()
        _ = try offer(b, "Candle", category: .other)
        b.setAcceptable(SeedID.item(1), true)
        #expect(b.findSwaps().proposals.isEmpty)
    }

    @Test func simulatedTestParticipantsCanBeSwitchedOff() throws {
        let (store, _) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        store.simulateTestParticipants = false
        #expect(store.findSwaps().proposals.isEmpty)
    }

    // MARK: Full happy path

    @Test func happyPathAwaitingConfirmedHandoverCompleted() throws {
        let (store, clock) = makeStore()
        let mine = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        let me = store.me!.id

        // Test participants answer within 2-6 s but never decide for me.
        run(store, clock, seconds: 7)
        var cur = try #require(store.proposals.first { $0.id == p.id })
        #expect(cur.status == .awaiting)
        #expect(cur.decisions[me] == .pending)
        #expect(cur.decisions.filter { $0.key != me }.values.allSatisfy { $0 == .accepted })
        #expect(store.item(mine.id)?.availability == .available)   // not reserved until confirmed

        store.accept(p.id)
        cur = store.proposals.first { $0.id == p.id }!
        #expect(cur.status == .confirmed)
        #expect(cur.confirmedAt != nil)
        for leg in cur.legs { #expect(store.item(leg.item)?.availability == .reserved) }
        #expect(invariantViolation(store) == nil)

        // wrong status for receipt yet
        #expect(!store.confirmReceived(p.id, code: cur.handoverCodes[me]!))
        run(store, clock, seconds: 3)
        cur = store.proposals.first { $0.id == p.id }!
        #expect(cur.status == .handover)

        // wrong code never counts, the right one does
        let code = cur.handoverCodes[me]!
        let wrong = code == "0000" ? "0001" : "0000"
        #expect(!store.confirmReceived(p.id, code: wrong))
        #expect(store.confirmReceived(p.id, code: " \(code) "))
        #expect(store.proposals.first { $0.id == p.id }!.received[me] == true)

        // the giver's code is shown to the giver, the receiver types it
        let giverCode = cur.codeToShare(givenBy: me)
        #expect(giverCode == cur.handoverCodes[cur.leg(givenBy: me)!.receiver])

        run(store, clock, seconds: 15)    // simulated receivers confirm theirs
        cur = store.proposals.first { $0.id == p.id }!
        #expect(cur.status == .completed)
        for leg in cur.legs { #expect(store.item(leg.item)?.availability == .swapped) }
        #expect(store.myItem == nil)
        #expect(store.myActiveProposal == nil)
        #expect(store.recirculatedItemCount == cur.size)
        #expect(invariantViolation(store) == nil)
    }

    @Test func swapDoesNotCompleteUntilEveryReceiverConfirms() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        run(store, clock, seconds: 7)
        store.accept(p.id)
        run(store, clock, seconds: 2)               // handover opens; test receivers have not confirmed yet
        let cur = store.proposals.first { $0.id == p.id }!
        #expect(cur.status == .handover)
        #expect(store.confirmReceived(p.id, code: cur.handoverCodes[store.me!.id]!))
        // no tick has run: the others' receipts are still outstanding, so it must not be completed
        #expect(store.proposals.first { $0.id == p.id }!.status == .handover)
        #expect(store.proposals.first { $0.id == p.id }!.receivedCount == 1)
    }

    // MARK: Cancellation paths

    @Test func rejectionByAParticipantCancelsAndReleases() throws {
        let (store, clock) = makeStore()
        _ = try offer(store, "Ukulele", category: .music)
        store.setAcceptable(SeedID.item(6), true)           // Viktor's vinyl: Viktor always declines
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        #expect(p.involves(SeedID.person(6)))
        store.accept(p.id)
        run(store, clock, seconds: 7)
        let cur = store.proposals.first { $0.id == p.id }!
        #expect(cur.status == .declined(by: SeedID.person(6)))
        #expect(store.myActiveProposal == nil)
        for leg in cur.legs { #expect(store.item(leg.item)?.availability == .available) }
        #expect(invariantViolation(store) == nil)

        // the same cycle is never proposed again; whatever is proposed is a different cycle
        let sig = MatchingEngine.signature(of: cur.legs)
        for q in store.findSwaps().proposals { #expect(MatchingEngine.signature(of: q.legs) != sig) }
        #expect(invariantViolation(store) == nil)
    }

    @Test func myDeclineCancelsTheWholeOffer() throws {
        let (store, _) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        store.decline(p.id)
        let cur = store.proposals.first { $0.id == p.id }!
        #expect(cur.status == .declined(by: store.me!.id))
        #expect(cur.decisions[store.me!.id] == .declined)
        #expect(store.myActiveProposal == nil)
        #expect(store.myItem?.availability == .available)
    }

    @Test func cancelAfterAcceptingReleasesReservedItems() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        run(store, clock, seconds: 7)
        store.accept(p.id)
        #expect(store.proposals.first { $0.id == p.id }!.status == .confirmed)
        store.decline(p.id)
        let cur = store.proposals.first { $0.id == p.id }!
        if case .canceled = cur.status {} else { Issue.record("expected canceled, got \(cur.status)") }
        for leg in cur.legs { #expect(store.item(leg.item)?.availability == .available) }
    }

    @Test func unansweredProposalExpiresAfterTenMinutes() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        // I never answer. Time passes beyond the lifetime.
        clock.advance(599); store.tick()
        #expect(store.proposals.first { $0.id == p.id }!.status == .awaiting)
        clock.advance(2); store.tick()
        #expect(store.proposals.first { $0.id == p.id }!.status == .expired)
        #expect(store.myActiveProposal == nil)
        #expect(store.myItem?.availability == .available)
        #expect(invariantViolation(store) == nil)
        // and a fresh search works again
        #expect(!store.findSwaps().proposals.isEmpty)
    }

    @Test func fastForwardShowsExpiry() throws {
        let (store, _) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        store.fastForward(601)
        #expect(store.proposals.first { $0.id == p.id }!.status == .expired)
    }

    @Test func theUnreliableProfileSometimesLetsProposalsExpire() throws {
        // Elitsa (4) owns the plant and is the "sometimes ignores" profile. Over many proposals both
        // outcomes must appear.
        var expired = 0, confirmed = 0
        for seed in 0..<40 {
            let (store, clock) = makeStore(seed: UInt64(seed))
            _ = try offer(store, "Kettle", category: .home)
            store.setAcceptable(SeedID.item(2), true)    // Gergana's Catan: Gergana accepts books/plants, Elitsa's plant
            store.setAcceptable(SeedID.item(4), true)
            guard let p = store.findSwaps().proposals.first(where: { $0.involves(store.me!.id) }),
                  p.involves(SeedID.person(4)) else { continue }
            store.accept(p.id)
            run(store, clock, seconds: 8)
            switch store.proposals.first(where: { $0.id == p.id })!.status {
            case .confirmed, .handover, .completed: confirmed += 1
            case .awaiting:
                store.fastForward(700)
                if store.proposals.first(where: { $0.id == p.id })!.status == .expired { expired += 1 }
            default: break
            }
        }
        #expect(expired > 0 && confirmed > 0, "expired \(expired), confirmed \(confirmed)")
    }

    @Test func withdrawalInvalidatesAwaitingProposals() throws {
        let (store, _) = makeStore()
        let mine = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        try store.withdrawMyItem()
        let cur = store.proposals.first { $0.id == p.id }!
        if case .canceled(let reason) = cur.status { #expect(reason.contains("withdrew")) }
        else { Issue.record("expected canceled, got \(cur.status)") }
        #expect(store.item(mine.id)?.availability == .withdrawn)
        #expect(store.myItem == nil)
        #expect(store.myActiveProposal == nil)
        // test participants stop wanting the withdrawn item
        #expect(!store.wants.values.contains { $0.acceptable.contains(mine.id) })
        // and the engine finds nothing with it gone
        #expect(store.findSwaps().proposals.isEmpty)
        // a new item can be offered afterwards
        _ = try offer(store, "Replacement")
        try store.withdrawMyItem()
        #expect(throws: SwapError.noActiveItem) { try store.withdrawMyItem() }
    }

    @Test func confirmedItemCannotBeWithdrawn() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        run(store, clock, seconds: 7)
        store.accept(p.id)
        #expect(throws: SwapError.itemLocked) { try store.withdrawMyItem() }
        #expect(store.myItem?.availability == .reserved)
    }

    @Test func reportingAProblemRecordsADisputeAndNeverClaimsCompletion() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        run(store, clock, seconds: 7)
        store.accept(p.id)
        run(store, clock, seconds: 3)
        store.reportProblem(p.id, reason: "Speaker does not turn on")
        let cur = store.proposals.first { $0.id == p.id }!
        #expect(cur.status == .disputed(reason: "Speaker does not turn on"))
        for leg in cur.legs { #expect(store.item(leg.item)?.availability != .reserved) }
        #expect(store.myActiveProposal == nil)
        run(store, clock, seconds: 30)
        #expect(store.proposals.first { $0.id == p.id }!.status == .disputed(reason: "Speaker does not turn on"))
    }

    @Test func preferenceChangesDoNotAlterAConfirmedProposal() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        run(store, clock, seconds: 7)
        store.accept(p.id)
        let before = store.proposals.first { $0.id == p.id }!
        store.setAcceptable(SeedID.item(1), false)
        store.reorderAcceptable([])
        #expect(store.proposals.first { $0.id == p.id }! == before)
        run(store, clock, seconds: 3)
        #expect(store.proposals.first { $0.id == p.id }!.status == .handover)
    }

    // MARK: Randomised properties

    /// 200 seeds of random play: no item or person is ever in two live proposals, and lifecycle state stays consistent.
    @Test func duplicateAllocationNeverHappensOver200Seeds() throws {
        for seed in 0..<200 {
            var g = rng(UInt64(seed))
            let (store, clock) = makeStore(seed: UInt64(seed))
            let categories = ItemCategory.allCases
            if Bool.random(using: &g) {
                _ = try offer(store, "Thing \(seed)", category: categories.randomElement(using: &g)!)
            }
            for _ in 0..<Int.random(in: 0...6, using: &g) {
                if let pick = store.availableItems.randomElement(using: &g) { store.setAcceptable(pick.id, true) }
            }
            for step in 0..<30 {
                switch Int.random(in: 0..<8, using: &g) {
                case 0, 1: store.findSwaps()
                case 2:
                    if let p = store.myActiveProposal { store.accept(p.id) }
                case 3:
                    if let p = store.myActiveProposal, Int.random(in: 0..<4, using: &g) == 0 { store.decline(p.id) }
                case 4:
                    if let p = store.myActiveProposal, p.status == .handover,
                       let code = p.handoverCodes[store.me!.id] { _ = store.confirmReceived(p.id, code: code) }
                case 5:
                    if Int.random(in: 0..<6, using: &g) == 0 { try? store.withdrawMyItem() }
                    else if store.myItem == nil { _ = try? offer(store, "Again \(step)", category: categories.randomElement(using: &g)!) }
                case 6:
                    if let pick = store.availableItems.randomElement(using: &g) {
                        store.setAcceptable(pick.id, Bool.random(using: &g))
                    }
                default:
                    store.fastForward(Double(Int.random(in: 0...200, using: &g)))
                }
                run(store, clock, seconds: Int.random(in: 0...4, using: &g))
                if let bad = invariantViolation(store) { Issue.record("seed \(seed) step \(step): \(bad)"); return }
            }
        }
    }

    @Test func tickIsDeterministicForAGivenSeed() throws {
        func play() throws -> [ProposalStatus] {
            let (store, clock) = makeStore(seed: 42)
            _ = try offer(store)
            store.setAcceptable(SeedID.item(1), true)
            let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
            run(store, clock, seconds: 7)
            store.accept(p.id)
            run(store, clock, seconds: 20)
            return store.proposals.map(\.status)
        }
        #expect(try play() == play())
    }

    // MARK: Persistence, reset, preview

    @Test func persistenceRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = TestClock()
        let (a, _) = makeStore(clock: clock, persistence: url)
        let mine = try offer(a)
        a.setAcceptable(SeedID.item(1), true)
        a.setRequest("desk")
        let p = try #require(a.findSwaps().proposals.first { $0.involves(a.me!.id) })
        run(a, clock, seconds: 7)
        a.accept(p.id)

        let (b, _) = makeStore(clock: clock, persistence: url, onboarded: false)
        #expect(b.me == a.me)
        #expect(b.myItem == mine || b.myItem?.id == mine.id)
        #expect(b.myWants == a.myWants)
        #expect(b.proposals == a.proposals)
        #expect(b.items == a.items)
        #expect(b.participants.count == a.participants.count)
        #expect(b.proposals.first { $0.id == p.id }?.status == .confirmed)
        #expect(b.myActiveProposal?.id == p.id)
    }

    @Test func corruptPersistenceFallsBackToSeed() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)
        let (store, _) = makeStore(persistence: url, onboarded: false)
        #expect(store.participants.filter(\.isTestParticipant).count == 14)
        // the unreadable file is kept, not destroyed
        let found = backups(of: url)
        defer { found.forEach { try? FileManager.default.removeItem(at: $0) } }
        #expect(found.count == 1)
        #expect(try Data(contentsOf: found[0]) == Data("not json".utf8))
    }

    @Test func resetDemoRestoresSeedAndKeepsMe() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        store.findSwaps()
        run(store, clock, seconds: 7)
        store.resetDemo()
        #expect(store.me?.name == "Velin")
        #expect(store.myItem == nil)
        #expect(store.proposals.isEmpty)
        #expect(store.myWants == Wants())
        #expect(store.items.count == 14)
        #expect(store.availableItems.count == 14)
        #expect(store.participant(store.me!.id) != nil)
    }

    @Test func previewHasAnAwaitingThreePersonProposal() throws {
        let store = SwapStore.preview()
        #expect(store.me?.name == "Velin")
        let p = try #require(store.myActiveProposal)
        #expect(p.size == 3)
        #expect(p.status == .awaiting)
        #expect(p.decisions.values.allSatisfy { $0 == .pending })
        #expect(store.myItem != nil)
        #expect(p.legs.allSatisfy { store.participant($0.giver) != nil && store.item($0.item) != nil })
        #expect(invariantViolation(store) == nil)
    }

    @Test func communityChangeRelabelsTheTestCommunity() {
        let (store, _) = makeStore()
        store.community = "Prof. Asen Zlatarov University"
        #expect(store.participants.allSatisfy { $0.community == "Prof. Asen Zlatarov University" })
    }

    // MARK: Review fixes (regression tests)

    /// 1. An overdue proposal can never be accepted, declined into confirmation, or confirmed, even if tick() has not run.
    @Test func overdueProposalCannotBeAcceptedWithoutATick() throws {
        let (store, clock) = makeStore()
        let mine = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        run(store, clock, seconds: 7)                  // bots have accepted
        clock.advance(700)                             // no tick
        store.accept(p.id)
        let cur = store.proposals.first { $0.id == p.id }!
        #expect(cur.status == .expired)
        #expect(cur.decisions[store.me!.id] == .pending)
        #expect(store.item(mine.id)?.availability == .available)
        for leg in cur.legs { #expect(store.item(leg.item)?.availability == .available) }
        #expect(invariantViolation(store) == nil)
    }

    @Test func overdueProposalIsExpiredNotDeclinedOrCanceled() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        clock.advance(601)
        store.decline(p.id)
        #expect(store.proposals.first { $0.id == p.id }!.status == .expired)

        let (b, bc) = makeStore()
        _ = try offer(b)
        b.setAcceptable(SeedID.item(1), true)
        let q = try #require(b.findSwaps().proposals.first { $0.involves(b.me!.id) })
        bc.advance(601)
        try b.withdrawMyItem()
        #expect(b.proposals.first { $0.id == q.id }!.status == .expired)
    }

    @Test func findSwapsExpiresStaleProposalsFirst() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        clock.advance(601)       // no tick; a new search must not be blocked by the stale proposal
        let again = store.findSwaps()
        #expect(store.proposals.first { $0.id == p.id }!.status == .expired)
        #expect(again.proposals.contains { $0.involves(store.me!.id) })
    }

    /// 2. Double tap on "confirm" after the swap completed is still a success.
    @Test func confirmReceivedIsIdempotentAfterCompletion() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        run(store, clock, seconds: 7)
        store.accept(p.id)
        run(store, clock, seconds: 3)
        let code = store.proposals.first { $0.id == p.id }!.handoverCodes[store.me!.id]!
        #expect(store.confirmReceived(p.id, code: code))
        run(store, clock, seconds: 20)
        #expect(store.proposals.first { $0.id == p.id }!.status == .completed)
        #expect(store.confirmReceived(p.id, code: code))
        #expect(store.confirmReceived(p.id, code: "wrong"))       // already recorded: still true
    }

    /// 3. MatchReport exposes the fallback flag; the normal case is exact.
    @Test func matchReportSaysWhenTheResultIsExact() throws {
        let (store, _) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        #expect(store.findSwaps().usedFallback == false)
        let report = MatchReport(proposals: [], matched: [], unmatched: [], directOnlyMatched: 0, maxCycleLength: 5)
        #expect(report.usedFallback == false)
    }

    /// 4. publish() never overwrites an existing item that happens to share the id.
    @Test func publishWithAnExistingIdNeverDeletesThatItem() throws {
        let (store, _) = makeStore()
        let victim = try #require(store.item(SeedID.item(3)))
        let before = store.items.count
        try store.publish(Item(id: victim.id, ownerID: store.me!.id, title: "Mine", category: .tech))
        #expect(store.items.count == before + 1)
        #expect(store.item(victim.id) == victim)
        let mine = try #require(store.myItem)
        #expect(mine.id != victim.id && mine.title == "Mine")

        // also for my own old, withdrawn item
        try store.withdrawMyItem()
        let old = mine
        try store.publish(Item(id: old.id, ownerID: store.me!.id, title: "Again"))
        #expect(store.item(old.id)?.availability == .withdrawn)
        #expect(store.myItem?.title == "Again" && store.myItem?.id != old.id)
    }

    /// 5. Turning simulation off mid-handover must not strand the swap.
    @Test func switchingSimulationOffMidHandoverStillCompletes() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        run(store, clock, seconds: 7)
        store.accept(p.id)
        run(store, clock, seconds: 3)
        store.simulateTestParticipants = false
        let code = store.proposals.first { $0.id == p.id }!.handoverCodes[store.me!.id]!
        #expect(store.confirmReceived(p.id, code: code))
        run(store, clock, seconds: 20)
        #expect(store.proposals.first { $0.id == p.id }!.status == .completed)
    }

    @Test func switchingSimulationOffWhileAwaitingStillLetsBotsAnswer() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        store.simulateTestParticipants = false
        run(store, clock, seconds: 7)
        #expect(store.proposals.first { $0.id == p.id }!.decisions.filter { $0.key != store.me!.id }
            .values.allSatisfy { $0 == .accepted })
    }

    /// 6. Persistence: partial files load, bad files are kept as .bak, loading never writes.
    @Test func partialSnapshotLoadsAndLoadingDoesNotWrite() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = TestClock()
        let (a, _) = makeStore(clock: clock, persistence: url)
        let mine = try offer(a)
        a.setAcceptable(SeedID.item(1), true)

        // strip fields an older build would not have written
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        for key in ["version", "blocked", "simulate"] { json.removeValue(forKey: key) }
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let onDisk = try Data(contentsOf: url)

        let (b, _) = makeStore(clock: clock, persistence: url, onboarded: false)
        #expect(b.me == a.me)
        #expect(b.myItem?.id == mine.id)
        #expect(b.myWants == a.myWants)
        #expect(b.simulateTestParticipants == true)
        #expect(try Data(contentsOf: url) == onDisk, "load() must not write")
        #expect(backups(of: url).isEmpty)
    }

    @Test func newerSchemaIsKeptAsBackupNotOverwritten() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url); backups(of: url).forEach { try? FileManager.default.removeItem(at: $0) } }
        let future = Data(#"{"version": 999, "something": "new"}"#.utf8)
        try future.write(to: url)
        let (store, _) = makeStore(persistence: url, onboarded: false)
        #expect(store.participants.filter(\.isTestParticipant).count == 14)
        #expect(backups(of: url).count == 1)
        #expect(try Data(contentsOf: backups(of: url)[0]) == future)
    }

    @Test func proposalDecodesWithoutNewerFields() throws {
        let p = Proposal(legs: [Leg(giver: UUID(), receiver: UUID(), item: UUID())])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as? [String: Any])
        json.removeValue(forKey: "wrongCodeAttempts"); json.removeValue(forKey: "confirmedAt")
        let back = try JSONDecoder().decode(Proposal.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(back == p)
    }

    /// 7. Handover code entry locks after five wrong attempts.
    @Test func handoverCodeLocksAfterFiveWrongAttempts() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let me = store.me!.id
        let p = try #require(store.findSwaps().proposals.first { $0.involves(me) })
        run(store, clock, seconds: 7)
        store.accept(p.id)
        run(store, clock, seconds: 3)
        let code = store.proposals.first { $0.id == p.id }!.handoverCodes[me]!
        let wrong = code == "0000" ? "0001" : "0000"
        for attempt in 1...5 {
            #expect(!store.confirmReceived(p.id, code: wrong))
            #expect(store.proposals.first { $0.id == p.id }!.remainingCodeAttempts(for: me) == 5 - attempt)
        }
        let cur = store.proposals.first { $0.id == p.id }!
        #expect(cur.isCodeLocked(for: me))
        #expect(!store.confirmReceived(p.id, code: code), "locked: even the right code is refused")
        #expect(store.proposals.first { $0.id == p.id }!.received[me] == false)
        // the way out is reporting a problem
        store.reportProblem(p.id, reason: "Code does not match")
        #expect(store.proposals.first { $0.id == p.id }!.status == .disputed(reason: "Code does not match"))
    }

    /// 8. The impact line can separate simulated participants.
    @Test func impactCountsSeparateSimulatedParticipants() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        #expect(store.recirculatedItemCount == 0 && store.recirculatedBySimulated == 0)
        run(store, clock, seconds: 7)
        store.accept(p.id)
        run(store, clock, seconds: 3)
        _ = store.confirmReceived(p.id, code: store.proposals.first { $0.id == p.id }!.handoverCodes[store.me!.id]!)
        run(store, clock, seconds: 20)
        let size = store.proposals.first { $0.id == p.id }!.size
        #expect(store.recirculatedItemCount == size)
        #expect(store.recirculatedBySimulated == size - 1)    // only my item came from a real participant
    }

    /// 9. Taking back a pick cancels an awaiting proposal that depends on it, never a confirmed one.
    @Test func removingTheAcceptedPickCancelsAnAwaitingProposal() throws {
        let (store, _) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        let received = p.leg(receivedBy: store.me!.id)!.item
        #expect(received == SeedID.item(1))
        store.setAcceptable(SeedID.item(2), true)
        store.setAcceptable(SeedID.item(2), false)             // unrelated pick: untouched
        #expect(store.proposals.first { $0.id == p.id }!.status == .awaiting)
        store.setAcceptable(received, false)
        #expect(store.proposals.first { $0.id == p.id }!.status == .canceled(reason: "You removed an item from your picks"))
        #expect(store.myActiveProposal == nil)
        #expect(invariantViolation(store) == nil)
    }

    @Test func removingAPickDoesNotCancelAConfirmedProposal() throws {
        let (store, clock) = makeStore()
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        run(store, clock, seconds: 7)
        store.accept(p.id)
        store.setAcceptable(p.leg(receivedBy: store.me!.id)!.item, false)
        #expect(store.proposals.first { $0.id == p.id }!.status == .confirmed)
    }

    // MARK: Second review fixes (regression tests)

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString).json")
    }

    /// 1. A file that exists but cannot be read is never overwritten (e.g. Data Protection while locked).
    @Test func unreadableFileIsNeverOverwritten() throws {
        let url = tempURL()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
            backups(of: url).forEach { try? FileManager.default.removeItem(at: $0) }
        }
        let clock = TestClock()
        let (a, _) = makeStore(clock: clock, persistence: url)
        _ = try offer(a, "Precious")
        let original = try Data(contentsOf: url)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        let (b, _) = makeStore(clock: clock, persistence: url, onboarded: false)
        #expect(b.persistenceUnavailable)
        #expect(b.participants.filter(\.isTestParticipant).count == 14)   // seeded in memory

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        b.onboard(name: "Someone", community: "x")          // mutations
        b.setRequest("changed")
        b.resetDemo()
        #expect(try Data(contentsOf: url) == original, "the real file must stay untouched")
        #expect(backups(of: url).isEmpty)
    }

    @Test func missingFileIsNormalAndPersistenceStaysOn() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let (store, _) = makeStore(persistence: url, onboarded: false)
        #expect(!store.persistenceUnavailable)
        store.onboard(name: "Velin", community: "Burgas Free University")
        #expect(FileManager.default.fileExists(atPath: url.path))
        // a missing parent folder is the same thing
        let nested = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString)/s.json")
        let (other, _) = makeStore(persistence: nested, onboarded: false)
        #expect(!other.persistenceUnavailable)
        try? FileManager.default.removeItem(at: nested.deletingLastPathComponent())
    }

    /// 2. Two bad launches in a row keep both backups.
    @Test func consecutiveCorruptLaunchesKeepEveryBackup() throws {
        let url = tempURL()
        defer {
            try? FileManager.default.removeItem(at: url)
            backups(of: url).forEach { try? FileManager.default.removeItem(at: $0) }
        }
        try Data("first bad file".utf8).write(to: url)
        _ = makeStore(persistence: url, onboarded: false)
        try Data("second bad file".utf8).write(to: url)
        _ = makeStore(persistence: url, onboarded: false)
        let contents = try Set(backups(of: url).map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) })
        #expect(contents == ["first bad file", "second bad file"])
    }

    /// 4. Expiry found by expireOverdue() is saved even when the call then throws or returns early.
    @Test func expiryIsPersistedEvenWhenTheCallThrows() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = TestClock()
        let (store, _) = makeStore(clock: clock, persistence: url)
        var mine = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        clock.advance(601)
        mine.title = " "
        #expect(throws: SwapError.self) { try store.update(mine) }       // throws after the expiry check
        let (reloaded, _) = makeStore(clock: clock, persistence: url, onboarded: false)
        #expect(reloaded.proposals.first { $0.id == p.id }?.status == .expired)
    }

    @Test func expiryIsPersistedWhenSetAcceptableReturnsEarly() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = TestClock()
        let (store, _) = makeStore(clock: clock, persistence: url)
        _ = try offer(store)
        store.setAcceptable(SeedID.item(1), true)
        let p = try #require(store.findSwaps().proposals.first { $0.involves(store.me!.id) })
        clock.advance(601)
        store.setAcceptable(UUID(), true)                                 // unknown item: early return
        let (reloaded, _) = makeStore(clock: clock, persistence: url, onboarded: false)
        #expect(reloaded.proposals.first { $0.id == p.id }?.status == .expired)
    }

    /// 5. fastForward survives a relaunch (until resetDemo).
    @Test func fastForwardSurvivesRelaunch() throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = TestClock()
        let (a, _) = makeStore(clock: clock, persistence: url)
        _ = try offer(a)
        a.setAcceptable(SeedID.item(1), true)
        let p = try #require(a.findSwaps().proposals.first { $0.involves(a.me!.id) })
        a.fastForward(300)
        let (b, _) = makeStore(clock: clock, persistence: url, onboarded: false)
        b.tick()
        #expect(b.proposals.first { $0.id == p.id }?.status != .expired)     // 300 s of 600 used
        b.fastForward(301)
        #expect(b.proposals.first { $0.id == p.id }?.status == .expired)
        let (c, _) = makeStore(clock: clock, persistence: url, onboarded: false)
        c.resetDemo()
        let (d, _) = makeStore(clock: clock, persistence: url, onboarded: false)
        _ = try offer(d)
        d.setAcceptable(SeedID.item(1), true)
        let q = try #require(d.findSwaps().proposals.first { $0.involves(d.me!.id) })
        d.tick()
        #expect(d.proposals.first { $0.id == q.id }?.status == .awaiting)    // skew was reset
    }
}
