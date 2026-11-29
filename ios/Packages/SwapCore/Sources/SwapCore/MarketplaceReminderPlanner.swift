import Foundation

public struct MarketplaceReminderOffer: Sendable, Equatable {
    public let id: String
    public let status: String
    public let decision: String
    public let expiresAt: Date
    public let courierDeadline: Date?
    public let needsCourierAction: Bool
    public let canAcknowledgeCourierDelivery: Bool

    public init(
        id: String,
        status: String,
        decision: String,
        expiresAt: Date,
        courierDeadline: Date? = nil,
        needsCourierAction: Bool = false,
        canAcknowledgeCourierDelivery: Bool = false
    ) {
        self.id = id
        self.status = status
        self.decision = decision
        self.expiresAt = expiresAt
        self.courierDeadline = courierDeadline
        self.needsCourierAction = needsCourierAction
        self.canAcknowledgeCourierDelivery = canAcknowledgeCourierDelivery
    }
}

public struct MarketplaceReminder: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case newOffer
        case decisionDueSoon
        case courierDueSoon
        case courierReceiptReady
    }

    public let offerID: String
    public let kind: Kind
    /// `nil` means deliver as soon as the notification center accepts the request.
    public let fireAt: Date?
    public let title: String
    public let body: String

    public init(offerID: String, kind: Kind, fireAt: Date?, title: String, body: String) {
        self.offerID = offerID
        self.kind = kind
        self.fireAt = fireAt
        self.title = title
        self.body = body
    }
}

/// Pure planning keeps reminder rules testable without hitting a marketplace server.
public enum MarketplaceReminderPlanner {
    public static let leadTime: TimeInterval = 12 * 60 * 60

    public static func reminders(
        for offers: [MarketplaceReminderOffer],
        newlyObservedOfferIDs: Set<String>,
        now: Date = .now
    ) -> [MarketplaceReminder] {
        offers.flatMap { offer -> [MarketplaceReminder] in
            guard offer.status == "open" else { return [] }
            var result: [MarketplaceReminder] = []

            if newlyObservedOfferIDs.contains(offer.id), offer.decision == "pending", offer.expiresAt > now {
                let daysLeft = max(1, Int(ceil(offer.expiresAt.timeIntervalSince(now) / 86_400)))
                result.append(MarketplaceReminder(
                    offerID: offer.id,
                    kind: .newOffer,
                    fireAt: nil,
                    title: "A swap is waiting",
                    body: "You have a swap offer, \(daysLeft) \(daysLeft == 1 ? "day" : "days") left to decide."
                ))
            }

            if offer.decision == "pending", offer.expiresAt > now {
                let hoursLeft = max(1, Int(ceil(offer.expiresAt.timeIntervalSince(now) / 3_600)))
                result.append(MarketplaceReminder(
                    offerID: offer.id,
                    kind: .decisionDueSoon,
                    fireAt: max(now, offer.expiresAt.addingTimeInterval(-leadTime)),
                    title: "Your swap offer is ending soon",
                    body: hoursLeft > 12
                        ? "It’s your turn to decide. This offer expires within 12 hours."
                        : "It’s your turn to decide. This offer expires in about \(hoursLeft) \(hoursLeft == 1 ? "hour" : "hours")."
                ))
            }

            if offer.canAcknowledgeCourierDelivery {
                result.append(MarketplaceReminder(
                    offerID: offer.id,
                    kind: .courierReceiptReady,
                    fireAt: nil,
                    title: "Your courier delivery arrived",
                    body: "Confirm receipt in SWAP to finish this courier step."
                ))
            } else if offer.needsCourierAction, let deadline = offer.courierDeadline, deadline > now {
                let hoursLeft = max(1, Int(ceil(deadline.timeIntervalSince(now) / 3_600)))
                result.append(MarketplaceReminder(
                    offerID: offer.id,
                    kind: .courierDueSoon,
                    fireAt: max(now, deadline.addingTimeInterval(-leadTime)),
                    title: "Courier step due soon",
                    body: hoursLeft > 12
                        ? "Send your parcel before the SWAP hub intake deadline in 12 hours."
                        : "Send your parcel before the SWAP hub intake deadline in about \(hoursLeft) \(hoursLeft == 1 ? "hour" : "hours")."
                ))
            }

            return result
        }
    }
}
