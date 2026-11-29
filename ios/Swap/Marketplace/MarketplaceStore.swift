import CryptoKit
import Foundation
import Observation

@MainActor @Observable
final class MarketplaceStore {
    let client: MarketplaceClient
    private let reminderCenter = MarketplaceReminderCenter()
    var baseURL: URL { client.baseURL }
    private(set) var accountDeletion: MarketplaceAccountDeletion?
    private(set) var trader: MarketplaceTrader?
    private(set) var myListings: [MarketplaceListing] = []
    private(set) var discover: [MarketplaceListing] = []
    private(set) var offers: [MarketplaceOffer] = []
    private(set) var accountWants = MarketplaceWants(likes: [], request: "")
    private(set) var interests: [MarketplaceInterest] = []
    private(set) var courierSettings = MarketplaceCourierSettings(profile: nil, pickupOffices: [])
    private(set) var wantsSaving = false
    private(set) var wantsSaveError: String?
    private var accountWantsSupported = true
    private var wantsSaveVersion = 0
    private var wantsSaveTask: Task<Void, Never>?
    private(set) var notifications: [MarketplaceNotification] = []
    var errorMessage: String?
    var isLoading: Bool { activeOperations > 0 }
    var isConnected: Bool { trader != nil }
    var hasBackgroundSessionIdentity: Bool {
        guard let traderID = notificationTraderID else { return false }
        return isSharedSessionCurrent(traderID: traderID, epoch: sharedSessionEpoch())
    }
    private var activeOperations = 0
    private var refreshVersion = 0
    private var sessionVersion = 0
    private var nextDiscoverCursor: String?
    private var pollingErrorMessage: String?
    private var lastSuccessfulSnapshotAt: Date?
    private var notificationTraderID: String?
    private var offerSyncVersion = 0
    private(set) var isViewingMyItem = false
    var hasMoreDiscover: Bool { nextDiscoverCursor != nil }

    init(baseURL: URL) { client = MarketplaceClient(baseURL: baseURL) }
    init(client: MarketplaceClient) { self.client = client }

    func restoreSession() async throws {
        try await activity {
            accountDeletion = try client.storedDeletionReceipt()
            if accountDeletion?.status == "pending" {
                do { try await refreshDeletionStatus() } catch { errorMessage = "Deletion status could not be refreshed. You can try again." }
                if accountDeletion?.status == "completed" { return }
            }
            let version = sessionVersion
            let startingEpoch = sharedSessionEpoch()
            let startingTraderID = sharedTraderReference()
            let restored: MarketplaceTrader?
            do { restored = try await client.restoreSession() }
            catch let error as MarketplaceAPIError where error.status == 401 {
                guard sessionVersion == version, sharedSessionEpoch() == startingEpoch,
                      sharedTraderReference() == startingTraderID else { throw CancellationError() }
                notificationTraderID = nil
                persistTraderReference(nil)
                MarketplaceBackgroundRefresh.shared.detach(self)
                throw error
            }
            guard version == sessionVersion, sharedSessionEpoch() == startingEpoch,
                  sharedTraderReference() == startingTraderID else { throw CancellationError() }
            trader = restored
            notificationTraderID = restored?.id
            persistTraderReference(restored?.id)
            if restored?.deletionStatus == "pending", accountDeletion == nil {
                accountDeletion = MarketplaceAccountDeletion(status: "pending", statusUrl: nil, message: "Account deletion is pending while your deliveries are resolved.", support: nil, offerIds: nil)
            }
            if trader != nil { try await loadSnapshot() }
        }
    }

    func connect(displayName: String? = nil) async throws {
        try await activity {
            let version = sessionVersion
            let connected = try await client.connect(displayName: displayName)
            guard version == sessionVersion else { throw CancellationError() }
            trader = connected
            notificationTraderID = connected.id
            persistTraderReference(connected.id)
            accountDeletion = nil
            try await loadSnapshot()
        }
    }

    func signOut() throws {
        beginLocalSignOut()
        let signOutError: Error?
        do { try client.signOut(); signOutError = nil }
        catch { signOutError = error }
        finishLocalSignOut()
        if let signOutError { throw signOutError }
    }

    private func clearLocalAccount() {
        beginLocalSignOut()
        finishLocalSignOut()
    }

    private func beginLocalSignOut() {
        let signedOutTraderID = notificationTraderID ?? trader?.id
        if let signedOutTraderID {
            let endpoint = baseURL
            let traderID = signedOutTraderID
            let oldEpoch = sharedSessionEpoch()
            sessionVersion += 1
            refreshVersion += 1
            offerSyncVersion += 1
            let signedOutVersion = sessionVersion
            Task {
                await reminderCenter.cancelPending(baseURL: endpoint, traderID: traderID) {
                    sessionVersion >= signedOutVersion
                        && self.sharedTraderReference() != traderID
                        && (oldEpoch == nil || self.sharedSessionEpoch() != oldEpoch)
                }
            }
        } else {
            sessionVersion += 1
            refreshVersion += 1
            offerSyncVersion += 1
        }
    }

    private func finishLocalSignOut() {
        trader = nil
        notificationTraderID = nil
        persistTraderReference(nil)
        MarketplaceBackgroundRefresh.shared.detach(self)
        myListings = []
        discover = []
        offers = []
        notifications = []
        nextDiscoverCursor = nil
        accountWants = MarketplaceWants(likes: [], request: "")
        interests = []
        courierSettings = MarketplaceCourierSettings(profile: nil, pickupOffices: [])
        wantsSaveTask?.cancel()
        wantsSaveVersion += 1
        wantsSaveError = nil
        wantsSaving = false
        errorMessage = nil
    }

    func setViewingMyItem(_ isViewing: Bool) { isViewingMyItem = isViewing }
    func deleteAccount() async throws {
        let deletion = try await client.deleteAccount()
        accountDeletion = deletion
        if deletion.status == "pending" {
            refreshVersion += 1
            sessionVersion += 1
            wantsSaveTask?.cancel()
            notifications = []
            nextDiscoverCursor = nil
            discover = []
            myListings = []
            accountWants = MarketplaceWants(likes: [], request: "")
            interests = []
            courierSettings = MarketplaceCourierSettings(profile: nil, pickupOffices: [])
            wantsSaveVersion += 1
            wantsSaving = false
            wantsSaveError = nil
            try client.saveDeletionReceipt(deletion)
            offers = try await client.offers()
        } else {
            try completeLocalDeletion()
        }
    }

    func refreshDeletionStatus() async throws {
        guard let receipt = accountDeletion, receipt.status == "pending", receipt.statusUrl != nil else { return }
        let result = try await client.deletionStatus(receipt)
        if result.status == "completed" {
            try completeLocalDeletion()
        } else if result.status != "pending" {
            throw MarketplaceAPIError(status: 0, code: "invalid_deletion_status", message: "Deletion status is unavailable. Please try again.")
        }
    }

    private func completeLocalDeletion() throws {
        beginLocalSignOut()
        let result = Result { try client.signOut() }
        finishLocalSignOut()
        accountDeletion = .completed
        try client.clearDeletionReceipt()
        try result.get()
    }

    func reportSafety(_ target: MarketplaceSafetyTarget, reason: String) async throws {
        try await client.reportSafety(target, reason: reason)
    }

    func blockTrader(id: String) async throws {
        try await client.blockTrader(id: id)
        let hiddenIDs = Set(discover.filter { $0.owner.id == id }.map(\.id))
        discover.removeAll { $0.owner.id == id }
        accountWants.likes.removeAll { hiddenIDs.contains($0) }
        try await refresh()
    }

    func refresh() async throws {
        try await activity { try await loadSnapshot() }
    }

    func refreshForActivation() async {
        guard lastSuccessfulSnapshotAt.map({ Date().timeIntervalSince($0) >= 15 }) ?? true else { return }
        if isConnected { try? await refreshOfferRemindersOnly() }
        else { try? await restoreSession() }
    }

    func refreshForBackground() async throws {
        guard notificationTraderID != nil || restoreBackgroundIdentity() else {
            throw MarketplaceAPIError(status: 401, code: "session_missing", message: "Sign in to refresh marketplace offers.")
        }
        guard let traderID = notificationTraderID else { return }
        let session = sessionVersion
        offerSyncVersion += 1
        let requestVersion = offerSyncVersion
        guard let sharedEpoch = sharedSessionEpoch(),
              isSharedSessionCurrent(traderID: traderID, epoch: sharedEpoch) else { throw CancellationError() }
        let latestOffers: [MarketplaceOffer]
        do { latestOffers = try await client.offers() }
        catch let error as MarketplaceAPIError where error.status == 401 {
            guard sessionVersion == session, notificationTraderID == traderID,
                  offerSyncVersion == requestVersion,
                  isSharedSessionCurrent(traderID: traderID, epoch: sharedEpoch) else { throw CancellationError() }
            try? signOut()
            throw error
        } catch {
            guard sessionVersion == session, notificationTraderID == traderID,
                  offerSyncVersion == requestVersion,
                  isSharedSessionCurrent(traderID: traderID, epoch: sharedEpoch) else { throw CancellationError() }
            throw error
        }
        guard sessionVersion == session, notificationTraderID == traderID,
              offerSyncVersion == requestVersion,
              isSharedSessionCurrent(traderID: traderID, epoch: sharedEpoch) else { throw CancellationError() }
        offers = latestOffers
        lastSuccessfulSnapshotAt = .now
        await reminderCenter.synchronize(baseURL: baseURL, traderID: traderID, offers: offers) {
            sessionVersion == session && notificationTraderID == traderID && offerSyncVersion == requestVersion
                && isSharedSessionCurrent(traderID: traderID, epoch: sharedEpoch)
        }
        guard sessionVersion == session, notificationTraderID == traderID,
              offerSyncVersion == requestVersion,
              isSharedSessionCurrent(traderID: traderID, epoch: sharedEpoch) else { throw CancellationError() }
    }

    private func refreshOfferRemindersOnly() async throws {
        try await activity {
            try await refreshForBackground()
        }
    }

    private func refreshInProgressListings() async throws {
        guard isViewingMyItem, let traderID = trader?.id else { return }
        let session = sessionVersion
        guard let epoch = sharedSessionEpoch(),
              isSharedSessionCurrent(traderID: traderID, epoch: epoch) else { return }
        let listings = try await client.myListings()
        guard sessionVersion == session, trader?.id == traderID, isViewingMyItem,
              isSharedSessionCurrent(traderID: traderID, epoch: epoch),
              myListings.contains(where: { $0.status == "submitted" || $0.status == "valuating" || $0.estimateStatus == "pending" }) else { return }
        myListings = listings
    }

    private func restoreBackgroundIdentity() -> Bool {
        do {
            guard try client.restoreSavedToken(),
                  let savedTraderID = UserDefaults.standard.string(forKey: Self.traderReferenceKey(baseURL: baseURL)),
                  !savedTraderID.isEmpty else { return false }
            notificationTraderID = savedTraderID
            return true
        } catch {
            return false
        }
    }

    private func persistTraderReference(_ traderID: String?) {
        let key = Self.traderReferenceKey(baseURL: baseURL)
        let epochKey = Self.sessionEpochKey(baseURL: baseURL)
        if let traderID {
            if UserDefaults.standard.string(forKey: key) != traderID || UserDefaults.standard.string(forKey: epochKey) == nil {
                UserDefaults.standard.set(UUID().uuidString, forKey: epochKey)
            }
            UserDefaults.standard.set(traderID, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
            UserDefaults.standard.set(UUID().uuidString, forKey: epochKey)
        }
    }

    private func sharedSessionEpoch() -> String? {
        UserDefaults.standard.string(forKey: Self.sessionEpochKey(baseURL: baseURL))
    }

    private func sharedTraderReference() -> String? {
        UserDefaults.standard.string(forKey: Self.traderReferenceKey(baseURL: baseURL))
    }

    private func isSharedSessionCurrent(traderID: String, epoch: String?) -> Bool {
        guard let epoch else { return false }
        return UserDefaults.standard.string(forKey: Self.traderReferenceKey(baseURL: baseURL)) == traderID
            && sharedSessionEpoch() == epoch
    }

    private static func traderReferenceKey(baseURL: URL) -> String {
        let digest = SHA256.hash(data: Data(baseURL.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined().prefix(20)
        return "swap.marketplace.trader.\(digest)"
    }

    private static func sessionEpochKey(baseURL: URL) -> String {
        let digest = SHA256.hash(data: Data(baseURL.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined().prefix(20)
        return "swap.marketplace.session-epoch.\(digest)"
    }

    /// Call from a view task so SwiftUI cancels polling when the marketplace leaves the screen.
    func poll() async {
        while !Task.isCancelled && isConnected {
            do {
                try await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, isConnected else { return }
                if accountDeletion?.status == "pending" {
                    try await refreshDeletionStatus()
                    if isConnected { offers = try await client.offers() }
                } else {
                    try await refreshOfferRemindersOnly()
                    if isViewingMyItem,
                       myListings.contains(where: { $0.status == "submitted" || $0.status == "valuating" || $0.estimateStatus == "pending" }) {
                        try await refreshInProgressListings()
                    }
                }
                if let pollingErrorMessage, errorMessage == pollingErrorMessage { errorMessage = nil }
                pollingErrorMessage = nil
            } catch is CancellationError {
                if Task.isCancelled || !isConnected { return }
            }
            catch {
                if Task.isCancelled { return }
                pollingErrorMessage = error.localizedDescription
                errorMessage = pollingErrorMessage
            }
        }
    }

    func loadMoreDiscover() async throws {
        guard let cursor = nextDiscoverCursor else { return }
        try await activity {
            let version = refreshVersion
            let page = try await client.discover(cursor: cursor)
            guard version == refreshVersion, isConnected else { return }
            let existing = Set(discover.map(\.id))
            discover.append(contentsOf: page.items.filter { !existing.contains($0.id) })
            nextDiscoverCursor = page.nextCursor
        }
    }

    /// Selects a real published item with mutually comparable value bands and at least medium confidence.
    /// The caller passes current saved picks to exclude.
    func mysteryListing(for offer: MarketplaceListing, excluding pickedIDs: Set<String>) -> MarketplaceListing? {
        guard let trader,
              offer.owner.id == trader.id,
              offer.status == "published",
              let offerValue = offer.estimatedValue,
              Self.isValidValueBand(offerValue) else { return nil }

        let eligible = discover.filter {
            Self.isMysteryEligible($0, for: offer, ownerID: trader.id, excluding: pickedIDs)
        }
        return eligible.randomElement()
    }

    /// Kept pure so eligibility rules can be tested without a server or random selection.
    static func isMysteryEligible(
        _ candidate: MarketplaceListing,
        for offer: MarketplaceListing,
        ownerID: String,
        excluding pickedIDs: Set<String>
    ) -> Bool {
        guard candidate.status == "published",
              candidate.owner.id != ownerID,
              candidate.id != offer.id,
              !pickedIDs.contains(candidate.id),
              let offerValue = offer.estimatedValue,
              let value = candidate.estimatedValue,
              hasSufficientConfidence(offerValue.confidence),
              hasSufficientConfidence(value.confidence),
              isValidValueBand(value),
              isValidValueBand(offerValue),
              value.currency.caseInsensitiveCompare(offerValue.currency) == .orderedSame else { return false }
        let offerMidpoint = offerValue.low + (offerValue.high - offerValue.low) / 2
        let candidateMidpoint = value.low + (value.high - value.low) / 2
        return value.low <= offerMidpoint && offerMidpoint <= value.high
            && offerValue.low <= candidateMidpoint && candidateMidpoint <= offerValue.high
    }

    private static func hasSufficientConfidence(_ confidence: String?) -> Bool {
        confidence?.lowercased() == "medium" || confidence?.lowercased() == "high"
    }

    private static func isValidValueBand(_ value: MarketplaceEstimate) -> Bool {
        value.low.isFinite && value.high.isFinite && value.low >= 0 && value.high >= value.low && !value.currency.isEmpty
    }

    @discardableResult
    func createListing(_ input: MarketplaceListingInput) async throws -> MarketplaceListing {
        try await changeListing { try await client.createListing(input) }
    }
    @discardableResult
    func updateListing(id: String, input: MarketplaceListingInput) async throws -> MarketplaceListing {
        try await changeListing { try await client.updateListing(id: id, input: input) }
    }
    @discardableResult
    func submitListing(id: String) async throws -> MarketplaceListing {
        try await changeListing { try await client.submitListing(id: id) }
    }
    @discardableResult
    func approveListing(id: String, useSuggestedDescription: Bool = false, description: String? = nil) async throws -> MarketplaceListing {
        try await changeListing { try await client.approveListing(id: id, useSuggestedDescription: useSuggestedDescription, description: description) }
    }
    @discardableResult
    func rejectListing(id: String) async throws -> MarketplaceListing {
        try await changeListing { try await client.rejectListing(id: id) }
    }
    @discardableResult
    func withdrawListing(id: String) async throws -> MarketplaceListing {
        try await changeListing { try await client.withdrawListing(id: id) }
    }
    @discardableResult
    func uploadMedia(listingID: String, data: Data, filename: String, mimeType: String, kind: String,
                     sourceVideoID: String? = nil, atSeconds: Double? = nil) async throws -> MarketplaceMedia {
        try await activity {
            refreshVersion += 1
            let media = try await client.uploadMedia(listingID: listingID, data: data, filename: filename, mimeType: mimeType, kind: kind, sourceVideoID: sourceVideoID, atSeconds: atSeconds)
            await refreshAfterMutation()
            return media
        }
    }
    @discardableResult
    func uploadMedia(listingID: String, fileURL: URL, mimeType: String, kind: String,
                     sourceVideoID: String? = nil, atSeconds: Double? = nil) async throws -> MarketplaceMedia {
        try await activity {
            refreshVersion += 1
            let media = try await client.uploadMedia(listingID: listingID, fileURL: fileURL, mimeType: mimeType, kind: kind, sourceVideoID: sourceVideoID, atSeconds: atSeconds)
            await refreshAfterMutation()
            return media
        }
    }
    func deleteMedia(listingID: String, mediaID: String) async throws {
        try await activity {
            refreshVersion += 1
            try await client.deleteMedia(listingID: listingID, mediaID: mediaID)
            await refreshAfterMutation()
        }
    }
    func setWants(listingID: String, likes: [String], request: String = "") async throws {
        try await activity {
            refreshVersion += 1
            _ = try await client.setWants(listingID: listingID, likes: likes, request: request)
            await refreshAfterMutation()
        }
    }
    /// Serializes writes so rapid picks cannot be overwritten by an older request.
    func saveWants(likes: [String], request: String) {
        accountWants = MarketplaceWants(likes: likes, request: request)
        wantsSaveVersion += 1
        let revision = wantsSaveVersion
        let session = sessionVersion
        let desired = accountWants
        let previous = wantsSaveTask
        wantsSaving = true
        wantsSaveError = nil
        wantsSaveTask = Task {
            await previous?.value
            guard revision == wantsSaveVersion, session == sessionVersion else { return }
            do {
                if accountWantsSupported {
                    _ = try await client.setAccountWants(likes: desired.likes, request: desired.request)
                } else if let listing = listingForWants(choosing: nil) {
                    _ = try await client.setWants(listingID: listing.id, likes: desired.likes, request: desired.request)
                } else {
                    throw MarketplaceAPIError(status: 0, code: "wants_update_required", message: "Your marketplace needs an update before it can save picks without an item.")
                }
                guard revision == wantsSaveVersion, session == sessionVersion else { return }
                wantsSaving = false
                if !desired.likes.isEmpty, let trader {
                    let traderID = trader.id
                    let reminderVersion = offerSyncVersion
                    let reminderEpoch = sharedSessionEpoch()
                    await reminderCenter.requestPermissionAfterFirstSavedPick(
                        baseURL: baseURL,
                        traderID: traderID,
                        offers: offers
                    ) {
                        revision == wantsSaveVersion && session == sessionVersion
                            && self.trader?.id == traderID && offerSyncVersion == reminderVersion
                            && isSharedSessionCurrent(traderID: traderID, epoch: reminderEpoch)
                    }
                }
            } catch {
                guard revision == wantsSaveVersion, session == sessionVersion else { return }
                wantsSaving = false
                wantsSaveError = error.localizedDescription
            }
        }
    }

    func retrySavingWants() { saveWants(likes: accountWants.likes, request: accountWants.request) }

    func saveCourierProfile(_ profile: MarketplaceCourierProfile) async throws {
        courierSettings = try await client.setCourierProfile(profile)
    }

    @discardableResult
    func publishListing(id: String) async throws -> MarketplaceListing {
        try await changeListing { try await client.publishListing(id: id) }
    }

    func consentToSavedDelivery(offerID: String, termsVersion: String) async throws {
        try await changeOffer { try await client.consentToSavedDelivery(offerID: offerID, termsVersion: termsVersion) }
    }

    func reportValuation(listingID: String, reason: String, suggestedAmount: Double?) async throws {
        try await activity {
            try await client.reportValuation(listingID: listingID, reason: reason, suggestedAmount: suggestedAmount)
        }
    }
    func refreshOffers() async throws {
        try await activity {
            refreshVersion += 1
            _ = try await client.refreshOffers()
            await refreshAfterMutation()
        }
    }
    func acceptOffer(id: String) async throws { try await changeOffer { try await client.acceptOffer(id: id) } }
    func declineOffer(id: String) async throws { try await changeOffer { try await client.declineOffer(id: id) } }
    func cancelOffer(id: String) async throws { try await changeOffer { try await client.cancelOffer(id: id) } }
    func setHandover(offerID: String, input: MarketplaceHandoverInput) async throws {
        try await changeOffer { try await client.setHandover(offerID: offerID, input: input) }
    }
    func consentToDelivery(offerID: String, input: MarketplaceDeliveryConsent) async throws {
        try await changeOffer { try await client.consentToDelivery(offerID: offerID, input: input) }
    }
    func acknowledgeDelivery(offerID: String) async throws {
        try await changeOffer { try await client.acknowledgeDelivery(offerID: offerID) }
    }
    func reportDeliveryProblem(offerID: String, message: String) async throws {
        try await changeOffer { try await client.reportDeliveryProblem(offerID: offerID, message: message) }
    }
    func confirmReceived(offerID: String, code: String) async throws {
        try await changeOffer { try await client.confirmReceived(offerID: offerID, code: code) }
    }
    func markNotificationsRead() async throws {
        guard let lastID = notifications.map(\.id).max() else { return }
        try await activity {
            try await client.markNotificationsRead(upToID: lastID)
            for index in notifications.indices where notifications[index].id <= lastID { notifications[index].read = true }
        }
    }

    private func loadSnapshot(refreshDiscover: Bool = true) async throws {
        guard isConnected else { return }
        if accountDeletion?.status == "pending" || trader?.deletionStatus == "pending" {
            offers = try await client.offers()
            return
        }
        let session = sessionVersion
        guard let expectedTraderID = trader?.id,
              let sharedEpoch = sharedSessionEpoch(),
              isSharedSessionCurrent(traderID: expectedTraderID, epoch: sharedEpoch) else { return }
        refreshVersion += 1
        let version = refreshVersion
        offerSyncVersion += 1
        let reminderVersion = offerSyncVersion
        let listings = try await client.myListings()
        var page: MarketplacePage<MarketplaceListing>?
        if refreshDiscover { page = try await client.discover() }
        let swaps = try await client.offers()
        let updates = try await client.notifications(after: notifications.map(\.id).max() ?? 0)
        let wantsRevision = wantsSaveVersion
        var savedWants: MarketplaceWants?
        var incomingInterests: [MarketplaceInterest] = []
        var savedCourier: MarketplaceCourierSettings?
        do {
            savedWants = try await client.accountWants()
            accountWantsSupported = true
            incomingInterests = try await client.interests()
            savedCourier = try await client.courierSettings()
        } catch let error as MarketplaceAPIError where error.status == 404 {
            accountWantsSupported = false
            savedWants = listings.first(where: { $0.wants != nil })?.wants
        }
        guard version == refreshVersion, session == sessionVersion, isConnected,
              trader?.id == expectedTraderID,
              isSharedSessionCurrent(traderID: expectedTraderID, epoch: sharedEpoch) else { return }
        myListings = listings
        if let savedWants, wantsRevision == wantsSaveVersion, !wantsSaving, wantsSaveError == nil { accountWants = savedWants }
        interests = incomingInterests
        if let savedCourier { courierSettings = savedCourier }
        if let page {
            discover = page.items
            nextDiscoverCursor = page.nextCursor
        }
        let shouldUpdateOffers = offerSyncVersion == reminderVersion
        if shouldUpdateOffers { offers = swaps }
        let known = Set(notifications.map(\.id))
        notifications = (notifications + updates.filter { !known.contains($0.id) }).sorted { $0.id > $1.id }
        lastSuccessfulSnapshotAt = .now
        if shouldUpdateOffers, let trader {
            let traderID = trader.id
            await reminderCenter.synchronize(baseURL: baseURL, traderID: traderID, offers: offers) {
                sessionVersion == session && offerSyncVersion == reminderVersion && self.trader?.id == traderID
                    && isSharedSessionCurrent(traderID: traderID, epoch: sharedEpoch)
            }
        }
    }

    private func changeListing(_ operation: () async throws -> MarketplaceListing) async throws -> MarketplaceListing {
        try await activity {
            refreshVersion += 1
            let session = sessionVersion
            let listing = try await operation()
            guard session == sessionVersion else { throw CancellationError() }
            if let index = myListings.firstIndex(where: { $0.id == listing.id }) { myListings[index] = listing }
            else { myListings.insert(listing, at: 0) }
            await refreshAfterMutation()
            return listing
        }
    }

    private func changeOffer(_ operation: () async throws -> MarketplaceOffer) async throws {
        try await activity {
            refreshVersion += 1
            let session = sessionVersion
            do {
                let offer = try await operation()
                guard session == sessionVersion else { throw CancellationError() }
                if let index = offers.firstIndex(where: { $0.id == offer.id }) { offers[index] = offer }
                else { offers.insert(offer, at: 0) }
                await refreshAfterMutation()
            } catch {
                // Failed receive attempts change the remaining-attempt counter on the server.
                await refreshAfterMutation()
                throw error
            }
        }
    }

    private func refreshAfterMutation() async {
        do { try await loadSnapshot(refreshDiscover: false) }
        catch { errorMessage = "Your change was saved. Refresh failed: \(error.localizedDescription)" }
    }

    private func activity<Value>(_ operation: () async throws -> Value) async throws -> Value {
        activeOperations += 1
        errorMessage = nil
        pollingErrorMessage = nil
        defer { activeOperations -= 1 }
        do { return try await operation() }
        catch {
            if !Task.isCancelled && !(error is CancellationError) { errorMessage = error.localizedDescription }
            throw error
        }
    }
}
