import CryptoKit
import Foundation
import SwapCore
import UserNotifications

@MainActor
final class MarketplaceReminderCenter {
    private let center: UNUserNotificationCenter
    private let defaults: UserDefaults
    private static var plannedIDsByAccount: [String: Set<String>] = [:]
    private static var syncVersionByAccount: [String: Int] = [:]

    init(center: UNUserNotificationCenter = .current(), defaults: UserDefaults = .standard) {
        self.center = center
        self.defaults = defaults
    }

    func requestPermissionAfterFirstSavedPick(
        baseURL: URL,
        traderID: String,
        offers: [MarketplaceOffer],
        isCurrent: @MainActor () -> Bool
    ) async {
        let promptKey = "swap.marketplace.notifications.prompted"
        guard isCurrent(), !defaults.bool(forKey: promptKey) else { return }
        defaults.set(true, forKey: promptKey)

        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            guard isCurrent() else { return }
            if granted {
                await synchronize(baseURL: baseURL, traderID: traderID, offers: offers, isCurrent: isCurrent)
                guard isCurrent() else { return }
                APNSRegistration.registerIfEnabled()
            }
        } catch {
            // The system owns permission state. A failed request must not interrupt saving picks.
        }
    }

    func synchronize(
        baseURL: URL,
        traderID: String,
        offers: [MarketplaceOffer],
        isCurrent: @MainActor () -> Bool
    ) async {
        guard isCurrent() else { return }
        let account = accountNamespace(baseURL: baseURL, traderID: traderID)
        let knownKey = "swap.marketplace.reminders.known.\(account)"
        let currentIDs = Set(offers.map(\.id))
        let hasBaseline = defaults.object(forKey: knownKey) != nil
        let previousIDs = Set(defaults.stringArray(forKey: knownKey) ?? [])
        let newIDs = hasBaseline ? currentIDs.subtracting(previousIDs) : []

        let settings = await center.notificationSettings()
        guard isCurrent() else { return }
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            defaults.set(Array(previousIDs.union(currentIDs)).sorted(), forKey: knownKey)
            return
        }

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
        guard isCurrent() else { return }
        let syncVersion = (Self.syncVersionByAccount[account] ?? 0) + 1
        Self.syncVersionByAccount[account] = syncVersion
        Self.plannedIDsByAccount[account] = plannedIDs
        func isPlanCurrent() -> Bool {
            isCurrent() && Self.syncVersionByAccount[account] == syncVersion
        }
        let pending = await center.pendingNotificationRequests()
        guard isPlanCurrent() else { return }
        let obsoletePendingIDs = pending.map(\.identifier).filter { $0.hasPrefix(prefix) && !plannedIDs.contains($0) }
        if !obsoletePendingIDs.isEmpty { center.removePendingNotificationRequests(withIdentifiers: obsoletePendingIDs) }

        let delivered = await center.deliveredNotifications()
        guard isPlanCurrent() else { return }
        var scheduled = Set(defaults.stringArray(forKey: "swap.marketplace.reminders.scheduled") ?? [])
        scheduled.subtract(obsoletePendingIDs)
        let existingIDs = Set(pending.map(\.identifier) + delivered.map(\.request).map(\.identifier))
        var failedNewOfferIDs = Set<String>()
        for reminder in reminders {
            guard isPlanCurrent() else { return }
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
                guard isPlanCurrent() else {
                    if Self.plannedIDsByAccount[account]?.contains(identifier) != true {
                        center.removePendingNotificationRequests(withIdentifiers: [identifier])
                    }
                    return
                }
                scheduled.insert(identifier)
            } catch {
                if reminder.kind == .newOffer { failedNewOfferIDs.insert(reminder.offerID) }
            }
        }
        defaults.set(Array(scheduled.suffix(2_000)), forKey: "swap.marketplace.reminders.scheduled")
        guard isPlanCurrent() else { return }
        var seenIDs = hasBaseline ? previousIDs : []
        if !hasBaseline { seenIDs.formUnion(currentIDs) }
        for id in newIDs where !failedNewOfferIDs.contains(id) { seenIDs.insert(id) }
        defaults.set(Array(seenIDs).sorted(), forKey: knownKey)
    }

    func cancelPending(
        baseURL: URL,
        traderID: String,
        isCurrent: @MainActor () -> Bool
    ) async {
        guard isCurrent() else { return }
        let account = accountNamespace(baseURL: baseURL, traderID: traderID)
        let prefix = "swap.\(account)."
        Self.syncVersionByAccount[account, default: 0] += 1
        Self.plannedIDsByAccount[account] = []
        let pending = await center.pendingNotificationRequests()
        guard isCurrent() else { return }
        let identifiers = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        let key = "swap.marketplace.reminders.scheduled"
        let scheduled = Set(defaults.stringArray(forKey: key) ?? []).subtracting(identifiers)
        defaults.set(Array(scheduled), forKey: key)
        let delivered = await center.deliveredNotifications()
        guard isCurrent() else { return }
        center.removeDeliveredNotifications(withIdentifiers: delivered.map(\.request).map(\.identifier).filter { $0.hasPrefix(prefix) })
    }

    private func requestID(prefix: String, reminder: MarketplaceReminder) -> String {
        let material = "\(reminder.offerID)|\(reminder.kind.rawValue)"
        let digest = SHA256.hash(data: Data(material.utf8)).map { String(format: "%02x", $0) }.joined()
        return prefix + digest
    }

    private func accountNamespace(baseURL: URL, traderID: String) -> String {
        let material = "\(baseURL.absoluteString)|\(traderID)"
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
