import XCTest
@testable import SwapCore

final class MarketplaceReminderPlannerTests: XCTestCase {
    func testNewOfferSchedulesImmediateReminderAndDeadlineReminder() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let offer = MarketplaceReminderOffer(
            id: "offer-1", status: "open", decision: "pending",
            expiresAt: now.addingTimeInterval(48 * 60 * 60)
        )

        let reminders = MarketplaceReminderPlanner.reminders(
            for: [offer], newlyObservedOfferIDs: [offer.id], now: now
        )

        XCTAssertEqual(reminders.map(\.kind), [.newOffer, .decisionDueSoon])
        XCTAssertNil(reminders[0].fireAt)
        XCTAssertEqual(reminders[0].body, "You have a swap offer, 2 days left to decide.")
        XCTAssertEqual(reminders[1].fireAt, offer.expiresAt.addingTimeInterval(-MarketplaceReminderPlanner.leadTime))
    }

    func testUrgentAndCourierRemindersOnlyIncludeActionableOffers() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let urgent = MarketplaceReminderOffer(
            id: "urgent", status: "open", decision: "pending",
            expiresAt: now.addingTimeInterval(2 * 60 * 60),
            courierDeadline: now.addingTimeInterval(8 * 60 * 60), needsCourierAction: true
        )
        let received = MarketplaceReminderOffer(
            id: "received", status: "open", decision: "accepted",
            expiresAt: now.addingTimeInterval(48 * 60 * 60), canAcknowledgeCourierDelivery: true
        )
        let closed = MarketplaceReminderOffer(
            id: "closed", status: "completed", decision: "pending",
            expiresAt: now.addingTimeInterval(2 * 60 * 60)
        )

        let reminders = MarketplaceReminderPlanner.reminders(
            for: [urgent, received, closed], newlyObservedOfferIDs: [], now: now
        )

        XCTAssertEqual(reminders.map(\.kind), [.decisionDueSoon, .courierDueSoon, .courierReceiptReady])
        XCTAssertTrue(reminders.prefix(2).allSatisfy { $0.fireAt == now })
        XCTAssertTrue(reminders[0].body.contains("about 2 hours"))
        XCTAssertTrue(reminders[1].body.contains("about 8 hours"))
        XCTAssertFalse(reminders.contains { $0.offerID == closed.id })
    }
}
