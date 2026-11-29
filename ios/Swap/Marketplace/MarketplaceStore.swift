import Foundation
import Observation

@MainActor @Observable
final class MarketplaceStore {
    let client: MarketplaceClient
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
    private var activeOperations = 0
    private var refreshVersion = 0
    private var sessionVersion = 0
    private var nextDiscoverCursor: String?
    private var pollingErrorMessage: String?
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
            let restored = try await client.restoreSession()
            guard version == sessionVersion else { throw CancellationError() }
            trader = restored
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
            accountDeletion = nil
            try await loadSnapshot()
        }
    }

    func signOut() throws {
        try client.signOut()
        clearLocalAccount()
    }

    private func clearLocalAccount() {
        sessionVersion += 1
        refreshVersion += 1
        trader = nil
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
        let result = Result { try client.signOut() }
        clearLocalAccount()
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

    /// Call from a view task so SwiftUI cancels polling when the marketplace leaves the screen.
    func poll() async {
        while !Task.isCancelled && isConnected {
            do {
                try await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, isConnected else { return }
                if accountDeletion?.status == "pending" {
                    try await refreshDeletionStatus()
                    if isConnected { offers = try await client.offers() }
                } else {
                    try await loadSnapshot(refreshDiscover: false)
                }
                if let pollingErrorMessage, errorMessage == pollingErrorMessage { errorMessage = nil }
                pollingErrorMessage = nil
            } catch is CancellationError { return }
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

    /// Selects a real published item whose estimated range includes the midpoint of the
    /// connected trader's published offer. The caller passes current saved picks to exclude.
    func mysteryListing(for offer: MarketplaceListing, excluding pickedIDs: Set<String>) -> MarketplaceListing? {
        guard let trader,
              offer.owner.id == trader.id,
              offer.status == "published",
              let offerValue = offer.estimatedValue,
              Self.isValidValueBand(offerValue) else { return nil }

        let midpoint = offerValue.low + (offerValue.high - offerValue.low) / 2
        let eligible = discover.filter {
            Self.isMysteryEligible($0, for: offer, ownerID: trader.id, midpoint: midpoint, currency: offerValue.currency, excluding: pickedIDs)
        }
        return eligible.randomElement()
    }

    /// Kept pure so eligibility rules can be tested without a server or random selection.
    static func isMysteryEligible(
        _ candidate: MarketplaceListing,
        for offer: MarketplaceListing,
        ownerID: String,
        midpoint: Double,
        currency: String,
        excluding pickedIDs: Set<String>
    ) -> Bool {
        guard candidate.status == "published",
              candidate.owner.id != ownerID,
              candidate.id != offer.id,
              !pickedIDs.contains(candidate.id),
              let value = candidate.estimatedValue,
              isValidValueBand(value),
              value.currency.caseInsensitiveCompare(currency) == .orderedSame else { return false }
        return value.low <= midpoint && midpoint <= value.high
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
        refreshVersion += 1
        let version = refreshVersion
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
        guard version == refreshVersion, isConnected else { return }
        myListings = listings
        if let savedWants, wantsRevision == wantsSaveVersion, !wantsSaving, wantsSaveError == nil { accountWants = savedWants }
        interests = incomingInterests
        if let savedCourier { courierSettings = savedCourier }
        if let page {
            discover = page.items
            nextDiscoverCursor = page.nextCursor
        }
        offers = swaps
        let known = Set(notifications.map(\.id))
        notifications = (notifications + updates.filter { !known.contains($0.id) }).sorted { $0.id > $1.id }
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
