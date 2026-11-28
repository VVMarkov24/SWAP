import Foundation
import Observation

/// On-device marketplace state: community, wants, proposals and the simulated responders.
///
/// Lifecycle of a proposal: awaiting -> confirmed -> handover -> completed, or declined / expired /
/// canceled / disputed. Items are `.available` while awaiting, `.reserved` once confirmed, `.swapped` on
/// completion. No item or participant is ever in two live proposals.
@MainActor @Observable
public final class SwapStore {
    // MARK: Published state
    public internal(set) var me: Participant?
    /// Everyone in the community: the seeded test participants, plus `me` once onboarded.
    public internal(set) var participants: [Participant] = []
    public internal(set) var items: [Item] = []
    public internal(set) var wants: [UUID: Wants] = [:]
    public internal(set) var proposals: [Proposal] = []
    /// Test participants follow the user's community (they are a simulated community).
    public var community: String = SwapStore.defaultCommunity {
        didSet { communityChanged() }
    }
    /// When false, test participants are left out of new matching. Proposals already in flight keep being
    /// simulated to the end, so a swap can never stall half-way through.
    public var simulateTestParticipants: Bool = true {
        didSet { save() }
    }

    /// True when a saved file exists but could not be read (for example Data Protection while the device is
    /// locked at launch). The store then runs from the seed in memory and never writes to that file this
    /// session, so the real data is not overwritten. Tell the user changes will not be saved.
    public internal(set) var persistenceUnavailable = false

    // MARK: Configuration
    public static let defaultCommunity = "Burgas — Lazur & Center"
    /// Longest cycle the engine will propose (disclosed in the UI).
    public static let maxCycleLength = 5
    /// How long a proposal waits for everyone to accept.
    public let proposalLifetime: TimeInterval
    /// Pause between "everyone accepted" and the handover step opening.
    static let confirmDelay: TimeInterval = 2

    // MARK: Internals
    @ObservationIgnored let persistence: URL?
    @ObservationIgnored let clock: () -> Date
    @ObservationIgnored var skew: TimeInterval = 0
    @ObservationIgnored var rng: SplitMix64
    /// Signatures of cycles somebody declined; the engine never re-proposes them.
    @ObservationIgnored var blockedCycles: Set<String> = []
    /// True while loading from disk, so loading never writes.
    @ObservationIgnored var isLoading = false

    /// - Parameters:
    ///   - persistence: JSON file to load from and save to; nil keeps everything in memory.
    ///   - clock: time source (tests inject their own).
    ///   - seed: seeds codes, meeting-spot tie-breaks; nil is random.
    ///   - proposalLifetime: seconds before an unanswered proposal expires (default 10 minutes).
    public init(persistence: URL? = nil, clock: @escaping () -> Date = Date.init,
                seed: UInt64? = nil, proposalLifetime: TimeInterval = 600) {
        self.persistence = persistence
        self.clock = clock
        self.proposalLifetime = proposalLifetime
        self.rng = SplitMix64(seed: seed ?? UInt64.random(in: .min ... .max))
        isLoading = true
        if !load() { seedCommunity() }
        isLoading = false
    }

    var now: Date { clock().addingTimeInterval(skew) }

    // MARK: Onboarding

    public func onboard(name: String, community: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = clean.isEmpty ? "Me" : clean
        if var existing = me {
            existing.name = display
            existing.community = community
            me = existing
            if let i = participants.firstIndex(where: { $0.id == existing.id }) { participants[i] = existing }
        } else {
            let p = Participant(name: display, community: community, isTestParticipant: false,
                                avatarSymbol: "person.crop.circle.fill")
            me = p
            participants.append(p)
        }
        self.community = community   // didSet re-labels test participants and saves
    }

    // MARK: My offer and wants

    /// The item I currently offer (available or reserved in a confirmed swap).
    public var myItem: Item? {
        guard let id = me?.id else { return nil }
        return items.last { $0.ownerID == id && ($0.availability == .available || $0.availability == .reserved) }
    }

    public var myWants: Wants {
        guard let id = me?.id else { return Wants() }
        return wants[id] ?? Wants()
    }

    /// Other people's items that can still be picked: excludes mine, only `.available`.
    public var availableItems: [Item] {
        items.filter { $0.ownerID != me?.id && $0.availability == .available }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func publish(_ item: Item) throws {
        guard let me else { throw SwapError.notOnboarded }
        guard !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SwapError.emptyTitle }
        guard myItem == nil else { throw SwapError.alreadyOffering }
        var new = item
        if items.contains(where: { $0.id == item.id }) {
            // Never overwrite an existing item (mine from the past, or somebody else's): mint a new id.
            new = Item(ownerID: me.id, title: item.title, details: item.details, category: item.category,
                       condition: item.condition, defects: item.defects, handoverArea: item.handoverArea,
                       photo: item.photo, symbol: item.symbol)
        }
        new.ownerID = me.id
        new.availability = .available
        new.createdAt = now
        items.append(new)
        syncTestWants(for: new)
        save()
    }

    /// Edit my item. Only while it is not part of any live proposal.
    public func update(_ item: Item) throws {
        guard let me else { throw SwapError.notOnboarded }
        expireOverdueAndSave()
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { throw SwapError.noActiveItem }
        guard items[i].ownerID == me.id else { throw SwapError.notYourItem }
        guard items[i].availability == .available, !isInLiveProposal(item.id) else { throw SwapError.itemLocked }
        guard !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SwapError.emptyTitle }
        var new = item
        new.ownerID = me.id
        new.availability = .available
        new.createdAt = items[i].createdAt
        items[i] = new
        syncTestWants(for: new)
        save()
    }

    /// Withdraw my item. Cancels any awaiting proposal it is in; refused once the swap is confirmed.
    public func withdrawMyItem() throws {
        guard me != nil else { throw SwapError.notOnboarded }
        expireOverdueAndSave()
        guard let mine = myItem, let i = items.firstIndex(where: { $0.id == mine.id }) else { throw SwapError.noActiveItem }
        let locked = proposals.contains { ($0.status == .confirmed || $0.status == .handover) && $0.itemIDs.contains(mine.id) }
        guard mine.availability == .available, !locked else { throw SwapError.itemLocked }
        let who = me?.name ?? "A participant"
        for p in proposals.indices where proposals[p].status == .awaiting && proposals[p].itemIDs.contains(mine.id) {
            finish(p, .canceled(reason: "\(who) withdrew \(mine.title)."))
        }
        items[i].availability = .withdrawn
        syncTestWants(for: items[i])
        save()
    }

    public func setAcceptable(_ itemID: UUID, _ on: Bool) {
        guard let meID = me?.id else { return }
        expireOverdueAndSave()
        var w = wants[meID] ?? Wants()
        if on {
            guard let target = item(itemID), target.ownerID != meID, target.availability == .available else { return }
            guard !w.acceptable.contains(itemID) else { return }
            w.acceptable.append(itemID)
        } else {
            w.acceptable.removeAll { $0 == itemID }
            // Taking back a pick withdraws consent for a proposal that depends on it (never a confirmed one).
            for p in proposals.indices where proposals[p].status == .awaiting
                && proposals[p].leg(receivedBy: meID)?.item == itemID {
                finish(p, .canceled(reason: "You removed an item from your picks"))
            }
        }
        wants[meID] = w
        save()
    }

    /// New ranking, best first. Ids not currently acceptable are ignored; acceptable ids not listed keep their order at the end.
    public func reorderAcceptable(_ ids: [UUID]) {
        guard let meID = me?.id else { return }
        var w = wants[meID] ?? Wants()
        let current = Set(w.acceptable)
        var seen = Set<UUID>()
        let head = ids.filter { current.contains($0) && seen.insert($0).inserted }
        w.acceptable = head + w.acceptable.filter { !seen.contains($0) }
        wants[meID] = w
        save()
    }

    public func setRequest(_ text: String) {
        guard let meID = me?.id else { return }
        var w = wants[meID] ?? Wants()
        w.request = text
        wants[meID] = w
        save()
    }

    public func setDealBreakers(_ list: [String]) {
        guard let meID = me?.id else { return }
        var w = wants[meID] ?? Wants()
        w.dealBreakers = list
        wants[meID] = w
        save()
    }

    // MARK: Matching

    /// Runs the real engine over every free offer and creates awaiting proposals for the cycles it finds
    /// (including cycles among test participants only). Items and people already in a live proposal are
    /// left out. `proposals` in the report are only the newly created ones.
    @discardableResult
    public func findSwaps() -> MatchReport {
        expireOverdueAndSave()
        let busyPeople = Set(proposals.filter(\.isLive).flatMap(\.participantIDs))
        let busyItems = Set(proposals.filter(\.isLive).flatMap(\.itemIDs))

        var offers: [UUID: UUID] = [:]
        for item in items.sorted(by: { $0.createdAt < $1.createdAt }) where item.availability == .available {
            guard !busyItems.contains(item.id), !busyPeople.contains(item.ownerID) else { continue }
            if !simulateTestParticipants, participant(item.ownerID)?.isTestParticipant == true { continue }
            if offers[item.ownerID] == nil { offers[item.ownerID] = item.id }   // one item per participant
        }
        let offered = Set(offers.values)
        var acceptable: [UUID: [UUID]] = [:]
        for p in offers.keys { acceptable[p] = (wants[p]?.acceptable ?? []).filter(offered.contains) }

        let (cycles, usedFallback) = MatchingEngine.solveWithDiagnostics(
            offers: offers, acceptable: acceptable, maxCycleLength: Self.maxCycleLength, excluding: blockedCycles)
        let created = cycles.map(makeProposal)
        proposals.append(contentsOf: created)
        if !created.isEmpty { save() }

        let matched = Set(cycles.flatMap { $0.map(\.receiver) })
        return MatchReport(proposals: created, matched: matched,
                           unmatched: Set(offers.keys).subtracting(matched),
                           directOnlyMatched: MatchingEngine.directOnlyMatched(offers: offers, acceptable: acceptable),
                           maxCycleLength: Self.maxCycleLength, usedFallback: usedFallback)
    }

    /// My newest live proposal (awaiting, confirmed or in handover).
    public var myActiveProposal: Proposal? {
        guard let id = me?.id else { return nil }
        return proposals.last { $0.isLive && $0.involves(id) }
    }

    /// Contract addition: every proposal I am in, newest first (any status).
    public var myProposals: [Proposal] {
        guard let id = me?.id else { return [] }
        return proposals.filter { $0.involves(id) }.sorted { $0.createdAt > $1.createdAt }
    }

    /// Contract addition: items moved by completed swaps (for the honest impact line). This includes items
    /// from simulated test participants; use `recirculatedBySimulated` to say so.
    public var recirculatedItemCount: Int {
        proposals.filter { $0.status == .completed }.reduce(0) { $0 + $1.size }
    }

    /// Contract addition: how many of `recirculatedItemCount` were given by simulated test participants.
    /// Suggested wording: "4 items recirculated, 3 of them by simulated test participants".
    public var recirculatedBySimulated: Int {
        proposals.filter { $0.status == .completed }
            .flatMap(\.legs).filter { participant($0.giver)?.isTestParticipant == true }.count
    }

    // MARK: Decisions and handover

    public func accept(_ id: UUID) {
        guard let meID = me?.id, let p = proposalIndex(id) else { return }
        expireOverdueAndSave()   // an overdue proposal cannot be accepted
        guard proposals[p].status == .awaiting, proposals[p].decisions[meID] == .pending else { return }
        proposals[p].decisions[meID] = .accepted
        evaluate(p)
        save()
    }

    /// Declines the whole offer. After you accepted but before handover starts this cancels the swap.
    public func decline(_ id: UUID) {
        guard let meID = me?.id, let p = proposalIndex(id), proposals[p].involves(meID) else { return }
        expireOverdueAndSave()
        switch proposals[p].status {
        case .awaiting:
            proposals[p].decisions[meID] = .declined
            blockedCycles.insert(MatchingEngine.signature(of: proposals[p].legs))
            finish(p, .declined(by: meID))
        case .confirmed:
            finish(p, .canceled(reason: "\(me?.name ?? "A participant") cancelled after accepting."))
        default:
            return
        }
        save()
    }

    /// The receiver enters the code the giver read out. Returns true when receipt is recorded (repeat calls
    /// after receipt, even after completion, also return true). After `Proposal.maxCodeAttempts` wrong codes
    /// entry locks (`isCodeLocked(for:)`); the receiver can still `reportProblem`.
    /// Never show `handoverCodes[me]` to the receiver; it is the giver's to read out.
    public func confirmReceived(_ id: UUID, code: String) -> Bool {
        guard let meID = me?.id, let p = proposalIndex(id), proposals[p].leg(receivedBy: meID) != nil else { return false }
        if proposals[p].received[meID] == true,
           proposals[p].status == .handover || proposals[p].status == .completed { return true }
        guard proposals[p].status == .handover, !proposals[p].isCodeLocked(for: meID) else { return false }
        guard proposals[p].handoverCodes[meID] == code.trimmingCharacters(in: .whitespacesAndNewlines) else {
            proposals[p].wrongCodeAttempts[meID, default: 0] += 1
            save()
            return false
        }
        proposals[p].received[meID] = true
        completeIfDone(p)
        save()
        return true
    }

    /// Records a problem. Items already handed over count as swapped; the rest are released.
    public func reportProblem(_ id: UUID, reason: String) {
        guard let meID = me?.id, let p = proposalIndex(id), proposals[p].involves(meID) else { return }
        expireOverdueAndSave()
        guard proposals[p].status == .confirmed || proposals[p].status == .handover else { return }
        let received = proposals[p].received
        for leg in proposals[p].legs where received[leg.receiver] == true { setAvailability(leg.item, .swapped) }
        finish(p, .disputed(reason: reason))
        save()
    }

    public func participant(_ id: UUID) -> Participant? { participants.first { $0.id == id } }
    public func item(_ id: UUID) -> Item? { items.first { $0.id == id } }

    // MARK: Demo controls

    /// Contract addition: jump the store's clock forward (to show expiry without waiting 10 minutes), then tick.
    /// The jump is saved, so it survives a relaunch until `resetDemo()`.
    public func fastForward(_ seconds: TimeInterval) {
        skew += seconds
        tick()
        save()
    }

    /// Back to the seeded community. Keeps who I am; drops my item, wants, proposals and history.
    public func resetDemo() {
        proposals = []
        blockedCycles = []
        skew = 0
        wants = [:]
        seedCommunity()
        save()
    }

    /// Seeded, onboarded as "Velin", with an awaiting 3-person proposal (Velin -> Martin -> Yoana -> Velin).
    public static func preview() -> SwapStore {
        let store = SwapStore(seed: 2026)
        store.onboard(name: "Velin", community: defaultCommunity)
        guard let meID = store.me?.id else { return store }
        try? store.publish(Item(
            ownerID: meID, title: "Logitech MX Anywhere 3 mouse",
            details: "Graphite wireless mouse, USB-C charging, works with up to three devices.",
            category: .tech, condition: .good, defects: "Light wear on the scroll wheel. Charging cable included.",
            handoverArea: "Center, Sea Garden entrance", symbol: "computermouse"))
        store.setRequest("Something fun for the dorm")
        store.setAcceptable(SeedID.item(1), true)   // skateboard
        store.setAcceptable(SeedID.item(7), true)   // desk lamp
        // Real engine, on a small pool, so the preview proposal is a genuine 3-cycle.
        let pool = [meID, SeedID.person(1), SeedID.person(8)]
        var offers: [UUID: UUID] = [:]
        for p in pool { if let it = store.items.last(where: { $0.ownerID == p }) { offers[p] = it.id } }
        let accept = offers.keys.reduce(into: [UUID: [UUID]]()) { $0[$1] = store.wants[$1]?.acceptable ?? [] }
        for cycle in MatchingEngine.solve(offers: offers, acceptable: accept) {
            store.proposals.append(store.makeProposal(cycle))
        }
        return store
    }
}
