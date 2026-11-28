import Foundation

// Proposal mechanics, the simulated responders and persistence.
extension SwapStore {

    // MARK: Proposal bookkeeping

    func proposalIndex(_ id: UUID) -> Int? { proposals.firstIndex { $0.id == id } }

    func isInLiveProposal(_ itemID: UUID) -> Bool {
        proposals.contains { $0.isLive && $0.itemIDs.contains(itemID) }
    }

    /// Expires every awaiting proposal whose time is up. Runs before any mutation of a proposal, so an
    /// overdue proposal can never be accepted, whether or not `tick()` has run. Returns true if any changed.
    @discardableResult
    func expireOverdue() -> Bool {
        let now = self.now
        var changed = false
        for p in proposals.indices where proposals[p].status == .awaiting && now >= proposals[p].expiresAt {
            finish(p, .expired)
            changed = true
        }
        return changed
    }

    /// `expireOverdue()` plus a save, for entry points that may then return or throw without saving.
    func expireOverdueAndSave() {
        if expireOverdue() { save() }
    }

    func setAvailability(_ itemID: UUID, _ value: Availability) {
        if let i = items.firstIndex(where: { $0.id == itemID }) { items[i].availability = value }
    }

    func makeProposal(_ legs: [Leg]) -> Proposal {
        let created = now
        var codes: [UUID: String] = [:]
        for leg in legs {
            codes[leg.receiver] = String(format: "%04d", Int(rng.next() % 10_000))
        }
        return Proposal(legs: legs, createdAt: created,
                        expiresAt: created.addingTimeInterval(proposalLifetime),
                        meetingSpot: meetingSpot(for: legs), handoverCodes: codes)
    }

    /// The handover area most of the items in the cycle list; ties are broken by the store's seeded RNG.
    private func meetingSpot(for legs: [Leg]) -> String {
        let areas = legs.compactMap { item($0.item)?.handoverArea }.filter { !$0.isEmpty }
        guard !areas.isEmpty else { return "Center, Sea Garden entrance" }
        let counts = Dictionary(areas.map { ($0, 1) }, uniquingKeysWith: +)
        let top = counts.values.max() ?? 1
        let tied = counts.filter { $0.value == top }.keys.sorted()
        return tied[Int(rng.next() % UInt64(tied.count))]
    }

    /// Moves to `.confirmed` once everyone accepted (items become reserved).
    func evaluate(_ p: Int) {
        guard proposals[p].status == .awaiting else { return }
        guard proposals[p].decisions.values.allSatisfy({ $0 == .accepted }) else { return }
        guard proposals[p].legs.allSatisfy({ item($0.item)?.availability == .available }) else {
            finish(p, .canceled(reason: "An item is no longer available."))
            return
        }
        for leg in proposals[p].legs { setAvailability(leg.item, .reserved) }
        proposals[p].status = .confirmed
        proposals[p].confirmedAt = now
    }

    /// Ends a proposal with a non-completed status and releases reserved items.
    func finish(_ p: Int, _ status: ProposalStatus) {
        proposals[p].status = status
        for leg in proposals[p].legs where item(leg.item)?.availability == .reserved {
            setAvailability(leg.item, .available)
        }
    }

    func completeIfDone(_ p: Int) {
        guard proposals[p].status == .handover, proposals[p].received.values.allSatisfy({ $0 }) else { return }
        proposals[p].status = .completed
        for leg in proposals[p].legs { setAvailability(leg.item, .swapped) }
    }

    // MARK: Simulated responders

    /// Advance expiry and the simulated participants. Call about once a second.
    /// Test participants in a proposal always keep responding, even if `simulateTestParticipants` was
    /// switched off after it started (that switch only keeps them out of new matches).
    ///
    /// Test participants decide 2-6 s after a proposal appears (most accept; one profile always declines,
    /// one sometimes never answers), confirmed swaps open handover after 2 s, and test receivers confirm
    /// their own receipt 4-12 s into handover.
    public func tick() {
        let now = self.now
        var changed = false
        for p in proposals.indices {
            let before = proposals[p]
            switch proposals[p].status {
            case .awaiting:
                if now >= proposals[p].expiresAt {
                    finish(p, .expired)
                } else {
                    simulateDecisions(p, now: now)
                    evaluate(p)
                }
            case .confirmed:
                if let at = proposals[p].confirmedAt, now >= at.addingTimeInterval(Self.confirmDelay) {
                    proposals[p].status = .handover
                }
            case .handover:
                simulateReceipts(p, now: now)
                completeIfDone(p)
            default:
                break
            }
            if proposals[p] != before { changed = true }
        }
        if changed { save() }
    }

    private func simulateDecisions(_ p: Int, now: Date) {
        let proposal = proposals[p]
        let pending = proposal.decisions.filter { $0.value == .pending }.keys.sorted { $0.uuidString < $1.uuidString }
        for who in pending {
            guard let person = participant(who), person.isTestParticipant else { continue }
            let due = proposal.createdAt.addingTimeInterval(
                SeedData.delay(2, 6, proposal.id, who))
            guard now >= due else { continue }
            switch SeedData.behavior(of: who) {
            case .normal:
                proposals[p].decisions[who] = .accepted
            case .alwaysDeclines:
                proposals[p].decisions[who] = .declined
                blockedCycles.insert(MatchingEngine.signature(of: proposal.legs))
                finish(p, .declined(by: who))
                return
            case .sometimesIgnores:
                // Deterministic per proposal: about half the time this person never answers.
                if SeedData.hash(proposal.id, who) % 2 == 0 {
                    proposals[p].decisions[who] = .accepted
                }
            }
        }
    }

    private func simulateReceipts(_ p: Int, now: Date) {
        guard let at = proposals[p].confirmedAt else { return }
        let start = at.addingTimeInterval(Self.confirmDelay)
        for (receiver, done) in proposals[p].received where !done {
            guard participant(receiver)?.isTestParticipant == true else { continue }
            if now >= start.addingTimeInterval(SeedData.delay(4, 12, proposals[p].id, receiver)) {
                proposals[p].received[receiver] = true
            }
        }
    }

    // MARK: Test participants' interest in my item

    /// PREPARED DEMO INTEREST, not real preferences: seeded test participants accept my item when its
    /// category is one their profile likes (appended after their own picks). This is how a one-device demo
    /// gives the user's item somewhere to go; the UI must keep labelling these people as test participants.
    /// Withdrawn or unavailable items are removed again. It only adds edges; the engine still has to find
    /// a real cycle, so a no-match outcome remains possible.
    func syncTestWants(for item: Item) {
        for person in participants where person.isTestParticipant {
            var w = wants[person.id] ?? Wants()
            w.acceptable.removeAll { $0 == item.id }
            if item.availability == .available, SeedData.likes(person.id).contains(item.category) {
                w.acceptable.append(item.id)
            }
            wants[person.id] = w
        }
    }

    func communityChanged() {
        for i in participants.indices where participants[i].isTestParticipant || participants[i].id == me?.id {
            participants[i].community = community
        }
        if var m = me { m.community = community; me = m }
        save()
    }

    // MARK: Seeding

    /// Replaces the community with the seed (keeps `me`, if any).
    func seedCommunity() {
        let seeded = SeedData.build(now: now, community: community)
        participants = seeded.participants + (me.map { [$0] } ?? [])
        items = seeded.items
        wants = seeded.wants
    }

    // MARK: Persistence

    nonisolated static let schemaVersion = 1

    /// Every field except `version` is optional on disk, so older or partial files still load.
    private struct Snapshot: Codable {
        var version: Int
        var me: Participant?
        var participants: [Participant]
        var items: [Item]
        var wants: [UUID: Wants]
        var proposals: [Proposal]
        var community: String?
        var simulate: Bool
        var blocked: [String]
        var skew: TimeInterval

        init(version: Int = SwapStore.schemaVersion, me: Participant?, participants: [Participant], items: [Item],
             wants: [UUID: Wants], proposals: [Proposal], community: String?, simulate: Bool, blocked: [String],
             skew: TimeInterval = 0) {
            self.skew = skew
            self.version = version; self.me = me; self.participants = participants; self.items = items
            self.wants = wants; self.proposals = proposals; self.community = community
            self.simulate = simulate; self.blocked = blocked
        }

        enum CodingKeys: String, CodingKey {
            case version, me, participants, items, wants, proposals, community, simulate, blocked, skew
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            me = try c.decodeIfPresent(Participant.self, forKey: .me)
            participants = try c.decodeIfPresent([Participant].self, forKey: .participants) ?? []
            items = try c.decodeIfPresent([Item].self, forKey: .items) ?? []
            wants = try c.decodeIfPresent([UUID: Wants].self, forKey: .wants) ?? [:]
            proposals = try c.decodeIfPresent([Proposal].self, forKey: .proposals) ?? []
            community = try c.decodeIfPresent(String.self, forKey: .community)
            simulate = try c.decodeIfPresent(Bool.self, forKey: .simulate) ?? true
            blocked = try c.decodeIfPresent([String].self, forKey: .blocked) ?? []
            skew = try c.decodeIfPresent(TimeInterval.self, forKey: .skew) ?? 0
        }
    }

    private static func isMissingFile(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == CocoaError.fileReadNoSuchFile.rawValue
            || ns.code == CocoaError.fileNoSuchFile.rawValue { return true }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOENT) { return true }
        if let under = ns.userInfo[NSUnderlyingErrorKey] as? Error { return isMissingFile(under) }
        return false
    }

    func save() {
        guard !isLoading, !persistenceUnavailable, let url = persistence else { return }
        let snap = Snapshot(me: me, participants: participants, items: items, wants: wants,
                            proposals: proposals, community: community,
                            simulate: simulateTestParticipants, blocked: blockedCycles.sorted(), skew: skew)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(snap).write(to: url, options: .atomic)
        } catch {
            // Persistence is best-effort: the app keeps working from memory.
        }
    }

    /// Returns false when there is nothing usable to load.
    /// - A missing file is normal (first launch): seed and carry on.
    /// - A file that exists but cannot be read (permissions, Data Protection) is left alone: the store runs
    ///   in memory with `persistenceUnavailable` set and never writes to it.
    /// - A file that reads but does not decode, or is from a newer version, is moved to a unique
    ///   `<name>.bak-<timestamp>-<id>` first, so a fallback to the seed never destroys it. If the move
    ///   fails, persistence is switched off for the session instead.
    func load() -> Bool {
        guard let url = persistence else { return false }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            if !Self.isMissingFile(error) { persistenceUnavailable = true }
            return false
        }
        guard let snap = try? JSONDecoder().decode(Snapshot.self, from: data),
              snap.version <= Self.schemaVersion else {
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = url.appendingPathExtension("bak-\(stamp)-\(UUID().uuidString.prefix(6))")
            do { try FileManager.default.moveItem(at: url, to: backup) }
            catch { persistenceUnavailable = true }
            return false
        }
        me = snap.me
        participants = snap.participants
        items = snap.items
        wants = snap.wants
        proposals = snap.proposals
        blockedCycles = Set(snap.blocked)
        if let c = snap.community { community = c }
        simulateTestParticipants = snap.simulate
        skew = snap.skew
        if participants.filter(\.isTestParticipant).isEmpty && items.isEmpty { seedCommunity() }
        return true
    }
}

/// Small deterministic RNG (SplitMix64) so seeded stores are reproducible.
struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
