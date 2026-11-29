import CryptoKit
import Foundation
import SwapCore
import UserNotifications

@MainActor
final class MarketplaceReminderCenter {
    private let center: UNUserNotificationCenter
    private let defaults: UserDefaults

    init(center: UNUserNotificationCenter = .current(), defaults: UserDefaults = .standard) {
        self.center = center
        self.defaults = defaults
    }

    func requestPermissionAfterFirstSavedPick(
        baseURL: URL,
        traderID: String,
        offers: [MarketplaceOffer]
    ) async {
        let promptKey = "swap.marketplace.notifications.prompted"
        guard !defaults.bool(forKey: promptKey) else { return }
        defaults.set(true, forKey: promptKey)

        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            if granted {
                await synchronize(baseURL: baseURL, traderID: traderID, offers: offers)
                APNSRegistration.registerIfEnabled()
            }
        } catch {
            // The system owns permission state. A failed request must not interrupt saving picks.
        }
    }

    func synchronize(baseURL: URL, traderID: String, offers: [MarketplaceOffer]) async {
        let account = accountNamespace(baseURL: baseURL, traderID: traderID)
        let knownKey = "swap.marketplace.reminders.known.\(account)"
        let currentIDs = Set(offers.map(\.id))
        let hasBaseline = defaults.object(forKey: knownKey) != nil
        let previousIDs = Set(defaults.stringArray(forKey: knownKey) ?? [])
        let newIDs = hasBaseline ? currentIDs.subtracting(previousIDs) : []
        defaults.set(Array(currentIDs).sorted(), forKey: knownKey)

        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        let now = Date()
        let inputs = offers.compactMap { offer -> MarketplaceReminderOffer? in
            guard let expiry = Self.parseDate(offer.expiresAt) else { return nil }
            let deadline = offer.delivery?.intakeDeadlineAt.flatMap(Self.parseDate)
            let outgoingParcel = offer.delivery?.you?.giveParcel
            let needsCourierAction = offer.delivery?.phase == "collecting"
                && outgoingParcel?.status == "inbound"
                && [outgoingParcel?.carrier, outgoingParcel?.trackingNumber, outgoingParcel?.instructions]
                    .contains(where: { !($0?.isEmpty ?? true) })
            return MarketplaceReminderOffer(
                id: offer.id,
                status: offer.status,
                decision: offer.you.decision,
                expiresAt: expiry,
                courierDeadline: deadline,
                needsCourierAction: needsCourierAction,
                canAcknowledgeCourierDelivery: offer.delivery?.you?.canAcknowledge == true
            )
        }
        let reminders = MarketplaceReminderPlanner.reminders(
            for: inputs,
            newlyObservedOfferIDs: newIDs,
            now: now
        ).sorted { ($0.fireAt ?? now) < ($1.fireAt ?? now) }.prefix(60)

        let prefix = "swap.\(account)."
        let plannedIDs = Set(reminders.map { requestID(prefix: prefix, reminder: $0) })
        let pending = await center.pendingNotificationRequests()
        let obsoletePendingIDs = pending.map(\.identifier).filter { $0.hasPrefix(prefix) && !plannedIDs.contains($0) }
        if !obsoletePendingIDs.isEmpty { center.removePendingNotificationRequests(withIdentifiers: obsoletePendingIDs) }

        let delivered = await center.deliveredNotifications()
        var scheduled = Set(defaults.stringArray(forKey: "swap.marketplace.reminders.scheduled") ?? [])
        scheduled.subtract(obsoletePendingIDs)
        let existingIDs = Set(pending.map(\.identifier) + delivered.map(\.request).map(\.identifier))
        for reminder in reminders {
            let identifier = requestID(prefix: prefix, reminder: reminder)
            guard !existingIDs.contains(identifier), !scheduled.contains(identifier) else { continue }
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            content.userInfo = ["offerID": reminder.offerID, "destination": "swaps"]
            let trigger: UNNotificationTrigger? = reminder.fireAt.map { date in
                UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
            }
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
                scheduled.insert(identifier)
            } catch {
                // Keep the reminder eligible on the next refresh if the OS rejects this request.
            }
        }
        defaults.set(Array(scheduled.suffix(2_000)), forKey: "swap.marketplace.reminders.scheduled")
    }

    func cancelPending(baseURL: URL, traderID: String) async {
        let account = accountNamespace(baseURL: baseURL, traderID: traderID)
        let prefix = "swap.\(account)."
        let pending = await center.pendingNotificationRequests()
        let identifiers = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        let key = "swap.marketplace.reminders.scheduled"
        let scheduled = Set(defaults.stringArray(forKey: key) ?? []).subtracting(identifiers)
        defaults.set(Array(scheduled), forKey: key)
    }

    private func requestID(prefix: String, reminder: MarketplaceReminder) -> String {
        let material = "\(reminder.offerID)|\(reminder.kind.rawValue)"
        let digest = SHA256.hash(data: Data(material.utf8)).map { String(format: "%02x", $0) }.joined()
        return prefix + digest
    }

    private func accountNamespace(baseURL: URL, traderID: String) -> String {
        let material = "\(baseURL.absoluteString.lowercased())|\(traderID)"
        return SHA256.hash(data: Data(material.utf8)).map { String(format: "%02x", $0) }.joined().prefix(20).description
    }

    private static func parseDate(_ raw: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }
}
