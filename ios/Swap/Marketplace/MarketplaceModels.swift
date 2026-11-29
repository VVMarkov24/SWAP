import Foundation

struct MarketplaceTrader: Codable, Identifiable, Sendable {
    let id: String
    let displayName: String
    let isTest: Bool
    let deletionStatus: String?
}

struct MarketplaceAccountDeletion: Codable, Sendable {
    let status: String
    let statusUrl: String?
    let message: String?
    let support: String?
    let offerIds: [String]?

    static let completed = MarketplaceAccountDeletion(status: "completed", statusUrl: nil, message: nil, support: nil, offerIds: nil)
}

enum MarketplaceSafetyTarget: Identifiable, Sendable {
    case listing(id: String, title: String)
    case trader(MarketplaceTrader)

    var id: String {
        switch self {
        case .listing(let id, _): "listing-" + id
        case .trader(let trader): "trader-" + trader.id
        }
    }
    var title: String {
        switch self {
        case .listing(_, let title): title
        case .trader(let trader): trader.displayName
        }
    }
}

struct MarketplaceMoney: Codable, Sendable {
    var amount: Double
    var currency: String
}

struct MarketplaceEstimate: Codable, Sendable {
    let low: Double
    let high: Double
    let currency: String
    let confidence: String?
    let isEstimate: Bool?
    let note: String?
    let basis: String?
    let sourceCount: Int?

    var formatted: String {
        "\(low.formatted(.number.precision(.fractionLength(0...2))))–\(high.formatted(.number.precision(.fractionLength(0...2)))) \(currency)"
    }

    var basisSummary: String {
        switch basis ?? "unknown" {
        case "shop_prices": "From \(sourceCount ?? 0) shop prices"
        case "seller_price": "Based on seller’s price (not verified)"
        case "mock": "Demo estimate"
        default: "Estimate basis unavailable"
        }
    }
}

struct MarketplaceDefect: Codable, Sendable {
    var description: String
}

struct MarketplaceDetectedDefect: Codable, Sendable {
    let description: String
    let source: String
    let severity: String
    let mediaId: String?
}

struct MarketplaceMedia: Codable, Identifiable, Sendable {
    let id: String
    let kind: String
    let mimeType: String
    let sizeBytes: Int
    let url: String
    let sourceVideoId: String?
    let atSeconds: Double?
}

struct MarketplaceWants: Codable, Sendable {
    var likes: [String]
    var request: String
}

struct MarketplaceCourierProfile: Codable, Sendable {
    var contactName: String
    var phone: String
    var pickupOffice: MarketplacePickupOffice
}

struct MarketplaceCourierSettings: Codable, Sendable {
    let profile: MarketplaceCourierProfile?
    let pickupOffices: [MarketplacePickupOffice]
}

struct MarketplaceInterest: Codable, Identifiable, Sendable {
    let listing: MarketplaceListingSummary
    let count: Int
    let offerIds: [String]
    var id: String { listing.id }
}

struct MarketplacePriceSource: Codable, Sendable {
    let title: String
    let url: String
    let price: MarketplaceMoney?
    let retrievedAt: String
}

struct MarketplaceNewPrice: Codable, Sendable {
    let low: Double
    let high: Double
    let currency: String
    let sources: [MarketplacePriceSource]
}

struct MarketplaceIdentifiedProduct: Codable, Sendable {
    let brand: String?
    let model: String?
    let confidence: String
}

struct MarketplaceValuation: Codable, Sendable {
    let status: String
    let isEstimate: Bool
    let note: String
    let estimatedValue: MarketplaceEstimate?
    let confidence: String
    let identifiedProduct: MarketplaceIdentifiedProduct?
    let currentNewPrice: MarketplaceNewPrice?
    let estimatedPurchasePrice: MarketplaceEstimate?
    let reasoning: String
    let detectedDefects: [MarketplaceDetectedDefect]
    let mismatches: [String]
    let suggestedDescription: String?
    let questionsForSeller: [String]?
    let rejectionReason: String?
    let model: String
    let createdAt: String
}

struct MarketplaceListing: Codable, Identifiable, Sendable {
    let id: String
    let owner: MarketplaceTrader
    let status: String
    let title: String
    let category: String
    let description: String
    let brand: String?
    let model: String?
    let usageMonths: Int?
    let declaredDefects: [MarketplaceDefect]
    let estimatedValue: MarketplaceEstimate?
    let media: [MarketplaceMedia]
    let publishedAt: String?
    let publishedDescription: String?
    let purchasePrice: MarketplaceMoney?
    let purchaseDate: String?
    let locale: String?
    let marketCountry: String?
    let version: Int?
    let createdAt: String?
    let updatedAt: String?
    let submittedAt: String?
    let wants: MarketplaceWants?
    let valuation: MarketplaceValuation?
    let estimateStatus: String?

    var input: MarketplaceListingInput {
        MarketplaceListingInput(title: title, category: category, description: description, brand: brand, model: model,
                                purchasePrice: purchasePrice, purchaseDate: purchaseDate, usageMonths: usageMonths,
                                declaredDefects: declaredDefects, locale: locale, marketCountry: marketCountry)
    }
}

struct MarketplaceListingInput: Encodable, Sendable {
    var title = ""
    var category = "other"
    var description = ""
    var brand: String?
    var model: String?
    var purchasePrice: MarketplaceMoney?
    var purchaseDate: String?
    var usageMonths: Int?
    var declaredDefects: [MarketplaceDefect] = []
    var locale: String?
    var marketCountry: String?
}

struct MarketplaceListingSummary: Codable, Identifiable, Sendable {
    let id: String
    let ownerId: String
    let title: String
    let category: String
    let brand: String?
    let model: String?
    let estimatedValue: MarketplaceEstimate?
    let photoUrl: String?
}

struct MarketplaceOfferYou: Codable, Sendable {
    let decision: String
    let receiveRank: Int
    let gives: MarketplaceListingSummary
    let receives: MarketplaceListingSummary
    let givesTo: MarketplaceTrader
    let receivesFrom: MarketplaceTrader
    let received: Bool
}

struct MarketplaceOfferParticipant: Codable, Sendable {
    let trader: MarketplaceTrader
    let decision: String
    let gives: MarketplaceListingSummary
    let receives: MarketplaceListingSummary
    let received: Bool
}

struct MarketplaceHandoverInput: Codable, Sendable {
    var method: String
    var place: String?
    var at: String?
    var carrier: String?
    var note: String?
}

struct MarketplaceHandoverDetails: Codable, Sendable {
    let place: String?
    let at: String?
    let carrier: String?
    let note: String?
    let placeholder: Bool?
}

struct MarketplaceHandover: Codable, Sendable {
    let method: String?
    let details: MarketplaceHandoverDetails?
    let codeToShare: String?
    let codeAttemptsLeft: Int
    let codeLocked: Bool
}

struct MarketplacePickupOffice: Codable, Sendable {
    let carrier: String
    let officeId: String
    let officeName: String
}

struct MarketplaceDeliveryConsent: Encodable, Sendable {
    let termsVersion: String
    let pickupOffice: MarketplacePickupOffice
    let contactName: String
    let phone: String
}

struct MarketplaceDeliveryTerms: Codable, Sendable {
    let version: String
    let hubName: String
    let hubAddress: String
    let contact: String
    let fees: String
    let returnProcedure: String
    let intakeDeadlineHours: Int
    let pickupOffices: [MarketplacePickupOffice]
    let custodian: String
    let operatingHours: String
    let feeCap: MarketplaceDeliveryFeeCap
}

struct MarketplaceDeliveryFeeCap: Codable, Sendable {
    let amount: Double
    let currency: String
}

struct MarketplaceDeliveryParcel: Codable, Sendable {
    let status: String
    let carrier: String?
    let trackingNumber: String?
    let instructions: String?
    let updatedAt: String?
}

struct MarketplaceDeliveryYou: Codable, Sendable {
    let receiptAcknowledged: Bool?
    let canAcknowledge: Bool?
    let consented: Bool
    let pickupOffice: MarketplacePickupOffice?
    let giveParcel: MarketplaceDeliveryParcel?
    let receiveParcel: MarketplaceDeliveryParcel?
}

struct MarketplaceDelivery: Codable, Sendable {
    let mode: String
    let available: Bool
    let reason: String?
    let terms: MarketplaceDeliveryTerms?
    let phase: String?
    let version: Int?
    let consentedCount: Int
    let you: MarketplaceDeliveryYou?
    let issueReason: String?
    let intakeDeadlineAt: String?
    let canCancel: Bool
}

struct MarketplaceFairness: Codable, Sendable {
    let maxValueGap: Double?
    let unestimatedLegs: Int
    let isEstimate: Bool
    let note: String
}

struct MarketplaceOffer: Codable, Identifiable, Sendable {
    let id: String
    let status: String
    let size: Int
    let createdAt: String
    let expiresAt: String
    let confirmedAt: String?
    let completedAt: String?
    let cancelReason: String?
    let declinedBy: String?
    let includesTestParticipants: Bool
    let valueFairness: MarketplaceFairness
    let acceptedCount: Int
    let you: MarketplaceOfferYou
    let participants: [MarketplaceOfferParticipant]
    let handover: MarketplaceHandover?
    let delivery: MarketplaceDelivery?
}

struct MarketplaceNotificationPayload: Codable, Sendable {
    let listingId: String?
    let offerId: String?
    let reason: String?
    let message: String?
    let questions: [String]?
}

struct MarketplaceNotification: Codable, Identifiable, Sendable {
    let id: Int
    let type: String
    let payload: MarketplaceNotificationPayload
    let createdAt: String
    var read: Bool

    var title: String {
        switch type {
        case "valuation_ready": "Your estimate is ready"
        case "needs_more_info": "Your item needs more detail"
        case "listing_rejected": "Item review complete"
        case "valuation_failed": "Item check needs another try"
        case "valuation_report_reviewed": "Price report reviewed"
        case "offer_new": "A swap is available"
        case "offer_accepted_by_other": "Someone accepted the swap"
        case "offer_confirmed": "Everyone accepted"
        case "offer_completed": "Swap completed"
        case "handover_received": "An item was received"
        case "handover_code_ready": "Your handover code is ready"
        case "handover_updated": "Handover details updated"
        case "offer_canceled": "Swap canceled"
        case "offer_declined": "Swap declined"
        case "offer_expired": "Swap expired"
        default: "Swap update"
        }
    }

    var message: String {
        payload.message ?? payload.reason ?? payload.questions?.joined(separator: " ") ?? title
    }
}

struct MarketplacePage<Item: Decodable & Sendable>: Decodable, Sendable {
    let items: [Item]
    let nextCursor: String?
}
