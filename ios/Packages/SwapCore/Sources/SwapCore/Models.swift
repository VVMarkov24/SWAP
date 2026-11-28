import Foundation

// MARK: - Enums

public enum ItemCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case tech, books, fashion, home, games, sport, music, collectibles, beauty, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tech: "Tech"
        case .books: "Books"
        case .fashion: "Fashion"
        case .home: "Home"
        case .games: "Games"
        case .sport: "Sport"
        case .music: "Music"
        case .collectibles: "Collectibles"
        case .beauty: "Beauty"
        case .other: "Other"
        }
    }

    /// SF Symbol name.
    public var symbol: String {
        switch self {
        case .tech: "laptopcomputer"
        case .books: "books.vertical"
        case .fashion: "tshirt"
        case .home: "house"
        case .games: "gamecontroller"
        case .sport: "figure.run"
        case .music: "music.note"
        case .collectibles: "rosette"
        case .beauty: "sparkles"
        case .other: "shippingbox"
        }
    }
}

public enum ItemCondition: String, CaseIterable, Codable, Sendable {
    case new, likeNew, good, fair

    public var title: String {
        switch self {
        case .new: "New"
        case .likeNew: "Like new"
        case .good: "Good"
        case .fair: "Fair"
        }
    }
}

public enum Availability: String, Codable, Sendable {
    case available, reserved, swapped, withdrawn
}

public enum Decision: String, Codable, Sendable {
    case pending, accepted, declined
}

public enum ProposalStatus: Codable, Sendable, Hashable {
    case awaiting
    case confirmed
    case handover
    case completed
    case declined(by: UUID)
    case expired
    case canceled(reason: String)
    case disputed(reason: String)

    /// Still occupies its items and participants (no other proposal may touch them).
    public var isLive: Bool {
        switch self {
        case .awaiting, .confirmed, .handover: true
        default: false
        }
    }
}

// MARK: - People and things

public struct Participant: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var community: String
    public var isTestParticipant: Bool
    public var avatarSymbol: String

    public init(id: UUID = UUID(), name: String, community: String,
                isTestParticipant: Bool = false, avatarSymbol: String = "person.crop.circle.fill") {
        self.id = id
        self.name = name
        self.community = community
        self.isTestParticipant = isTestParticipant
        self.avatarSymbol = avatarSymbol
    }
}

public struct Item: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var ownerID: UUID
    public var title: String
    public var details: String
    public var category: ItemCategory
    public var condition: ItemCondition
    public var defects: String
    public var handoverArea: String
    public var photo: Data?
    public var symbol: String
    public var availability: Availability
    public var createdAt: Date

    public init(id: UUID = UUID(), ownerID: UUID, title: String, details: String = "",
                category: ItemCategory = .other, condition: ItemCondition = .good,
                defects: String = "", handoverArea: String = "", photo: Data? = nil,
                symbol: String? = nil, availability: Availability = .available,
                createdAt: Date = Date()) {
        self.id = id
        self.ownerID = ownerID
        self.title = title
        self.details = details
        self.category = category
        self.condition = condition
        self.defects = defects
        self.handoverArea = handoverArea
        self.photo = photo
        self.symbol = symbol ?? category.symbol
        self.availability = availability
        self.createdAt = createdAt
    }
}

public struct Wants: Codable, Sendable, Hashable {
    /// Ordered = ranking, best first. Only items listed here are eligible for matching.
    public var acceptable: [UUID]
    public var request: String
    public var dealBreakers: [String]

    public init(acceptable: [UUID] = [], request: String = "", dealBreakers: [String] = []) {
        self.acceptable = acceptable
        self.request = request
        self.dealBreakers = dealBreakers
    }
}

// MARK: - Proposals

/// One item hop: `giver` hands `item` to `receiver`.
public struct Leg: Hashable, Codable, Sendable {
    public let giver: UUID
    public let receiver: UUID
    public let item: UUID

    public init(giver: UUID, receiver: UUID, item: UUID) {
        self.giver = giver
        self.receiver = receiver
        self.item = item
    }
}

public struct Proposal: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    /// In item-flow order: `legs[i].receiver == legs[i + 1].giver`, and the last receiver is the first giver.
    public let legs: [Leg]
    public var decisions: [UUID: Decision]
    public var status: ProposalStatus
    public let createdAt: Date
    public let expiresAt: Date
    public var meetingSpot: String
    /// By receiver. The giver reads this code to the receiver; the receiver types it to confirm receipt.
    /// UI RULE: never show `handoverCodes[me]` to the receiver. Show a giver only `codeToShare(givenBy:)`.
    public var handoverCodes: [UUID: String]
    /// By receiver: has this person confirmed they received their item?
    public var received: [UUID: Bool]
    /// Contract addition: when every party had accepted (drives confirmed -> handover).
    public var confirmedAt: Date?
    /// Contract addition: wrong handover codes typed so far, by receiver.
    public var wrongCodeAttempts: [UUID: Int]

    /// Wrong codes allowed per receiver before confirmation locks (the receiver can still report a problem).
    public static let maxCodeAttempts = 5

    public init(id: UUID = UUID(), legs: [Leg], decisions: [UUID: Decision]? = nil,
                status: ProposalStatus = .awaiting, createdAt: Date = Date(),
                expiresAt: Date? = nil, meetingSpot: String = "",
                handoverCodes: [UUID: String] = [:], received: [UUID: Bool]? = nil,
                confirmedAt: Date? = nil, wrongCodeAttempts: [UUID: Int] = [:]) {
        self.wrongCodeAttempts = wrongCodeAttempts
        self.id = id
        self.legs = legs
        self.decisions = decisions ?? Dictionary(uniqueKeysWithValues: legs.map { ($0.receiver, Decision.pending) })
        self.status = status
        self.createdAt = createdAt
        self.expiresAt = expiresAt ?? createdAt.addingTimeInterval(600)
        self.meetingSpot = meetingSpot
        self.handoverCodes = handoverCodes
        self.received = received ?? Dictionary(uniqueKeysWithValues: legs.map { ($0.receiver, false) })
        self.confirmedAt = confirmedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, legs, decisions, status, createdAt, expiresAt, meetingSpot, handoverCodes, received
        case confirmedAt, wrongCodeAttempts
    }

    /// Tolerant decoding: fields added after the first release fall back to defaults.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.legs = try c.decode([Leg].self, forKey: .legs)
        self.decisions = try c.decode([UUID: Decision].self, forKey: .decisions)
        self.status = try c.decode(ProposalStatus.self, forKey: .status)
        self.createdAt = try c.decode(Date.self, forKey: .createdAt)
        self.expiresAt = try c.decode(Date.self, forKey: .expiresAt)
        self.meetingSpot = try c.decodeIfPresent(String.self, forKey: .meetingSpot) ?? ""
        self.handoverCodes = try c.decodeIfPresent([UUID: String].self, forKey: .handoverCodes) ?? [:]
        self.received = try c.decodeIfPresent([UUID: Bool].self, forKey: .received) ?? [:]
        self.confirmedAt = try c.decodeIfPresent(Date.self, forKey: .confirmedAt)
        self.wrongCodeAttempts = try c.decodeIfPresent([UUID: Int].self, forKey: .wrongCodeAttempts) ?? [:]
    }

    public var size: Int { legs.count }

    /// Attempts left before this receiver's code entry locks.
    public func remainingCodeAttempts(for receiver: UUID) -> Int {
        max(0, Self.maxCodeAttempts - (wrongCodeAttempts[receiver] ?? 0))
    }
    public func isCodeLocked(for receiver: UUID) -> Bool { remainingCodeAttempts(for: receiver) == 0 }

    public func leg(givenBy id: UUID) -> Leg? { legs.first { $0.giver == id } }
    public func leg(receivedBy id: UUID) -> Leg? { legs.first { $0.receiver == id } }

    // Contract additions (conveniences)
    public var participantIDs: [UUID] { legs.map(\.receiver) }
    public func involves(_ participant: UUID) -> Bool { legs.contains { $0.receiver == participant } }
    public var itemIDs: [UUID] { legs.map(\.item) }
    public var isLive: Bool { status.isLive }
    /// The code `giver` must read out to the person receiving their item.
    public func codeToShare(givenBy giver: UUID) -> String? {
        guard let leg = leg(givenBy: giver) else { return nil }
        return handoverCodes[leg.receiver]
    }
    public var acceptedCount: Int { decisions.values.filter { $0 == .accepted }.count }
    public var receivedCount: Int { received.values.filter { $0 }.count }
}

public struct MatchReport: Sendable {
    public let proposals: [Proposal]
    public let matched: Set<UUID>
    public let unmatched: Set<UUID>
    /// Best result with two-person swaps only (baseline to show what circles add).
    public let directOnlyMatched: Int
    public let maxCycleLength: Int
    /// Contract addition: true when the input was too dense for the exact search and a greedy packing was
    /// used (valid, but possibly not the best). Normally false; disclose it if it ever is true.
    public let usedFallback: Bool

    public init(proposals: [Proposal], matched: Set<UUID>, unmatched: Set<UUID>,
                directOnlyMatched: Int, maxCycleLength: Int, usedFallback: Bool = false) {
        self.usedFallback = usedFallback
        self.proposals = proposals
        self.matched = matched
        self.unmatched = unmatched
        self.directOnlyMatched = directOnlyMatched
        self.maxCycleLength = maxCycleLength
    }
}

/// Contract addition: errors thrown by SwapStore's item operations.
public enum SwapError: Error, Equatable, LocalizedError {
    case notOnboarded, alreadyOffering, noActiveItem, notYourItem, emptyTitle, itemLocked

    public var errorDescription: String? {
        switch self {
        case .notOnboarded: "Choose a display name first."
        case .alreadyOffering: "You already have an item on offer. Withdraw it before offering another."
        case .noActiveItem: "You have no item on offer."
        case .notYourItem: "That item is not yours."
        case .emptyTitle: "Give your item a title."
        case .itemLocked: "This item is part of a swap in progress and cannot be changed right now."
        }
    }
}
