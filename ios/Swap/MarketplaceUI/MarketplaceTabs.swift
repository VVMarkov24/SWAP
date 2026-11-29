import SwiftUI
import SwapCore

@MainActor @Observable
final class MarketplaceNavigation {
    var tab: AppTab = .home
    var offerID: String?
    var wantsRequest: String?
    var wantsListingID: String?
    var activity = false
    var profile = false
    var error: String?
    var busy = false

    func run(_ action: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() }
            catch is CancellationError { }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct MarketplaceTabs: View {
    @Environment(MarketplaceStore.self) private var store
    @State private var navigation = MarketplaceNavigation()
    let exit: () -> Void

    var body: some View {
        @Bindable var navigation = navigation
        VStack(spacing: 0) {
            if let message = store.errorMessage {
                HStack {
                    Label(message, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                    Spacer()
                    Button("Retry") { navigation.run { try await store.refresh() } }
                        .font(.footnote.bold())
                }
                .padding(12)
                .background(Color.boneDeep)
                .foregroundStyle(Color.ink)
            }

            TabView(selection: $navigation.tab) {
                Tab("Home", systemImage: "point.topleft.down.to.point.bottomright.curvepath", value: AppTab.home) {
                    MarketplaceHome()
                }
                Tab("Swaps", systemImage: "arrow.triangle.2.circlepath", value: AppTab.swaps) {
                    MarketplaceSwaps()
                }
                .badge(store.offers.filter { $0.status == "open" && $0.size >= 3 && $0.delivery?.available == true && $0.you.decision == "pending" }.count)
                if store.accountDeletion?.status != "pending" {
                    Tab("My item", systemImage: "shippingbox", value: AppTab.myItem) { MarketplaceListings() }
                    Tab("Wants", systemImage: "heart", value: AppTab.wants) { MarketplaceWantsScreen() }
                }
            }
            .onChange(of: navigation.tab) { _, tab in
                store.setViewingMyItem(tab == .myItem)
                if tab == .discover { navigation.tab = .wants }
            }
            .tint(Color.emerald)
            .environment(navigation)
        }
        .onChange(of: store.accountDeletion?.status) { _, status in
            if status == "pending" {
                navigation.tab = .home
                navigation.activity = false
                navigation.wantsListingID = nil
                navigation.wantsRequest = nil
            }
        }
        .sheet(isPresented: $navigation.activity) { MarketplaceActivity().environment(navigation) }
        .sheet(isPresented: Binding(
            get: { navigation.offerID != nil }, set: { if !$0 { navigation.offerID = nil } }
        )) {
            if let id = navigation.offerID {
                MarketplaceHandoverScreen(id: id)
                    .environment(navigation)
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $navigation.profile) {
            MarketplaceProfile(exit: exit)
                .environment(navigation)
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            store.setViewingMyItem(navigation.tab == .myItem)
            if UserDefaults.standard.bool(forKey: "swap.notifications.openSwaps") {
                UserDefaults.standard.set(false, forKey: "swap.notifications.openSwaps")
                navigation.tab = .swaps
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .swapOpenSwaps)) { _ in
            UserDefaults.standard.set(false, forKey: "swap.notifications.openSwaps")
            navigation.tab = .swaps
        }
        .onDisappear { store.setViewingMyItem(false) }
        .alert("SWAP", isPresented: Binding(
            get: { navigation.error != nil }, set: { if !$0 { navigation.error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(navigation.error ?? "")
        }
    }
}

struct MarketplaceHome: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation
    @State private var wantsRequest = ""

    private var active: MarketplaceOffer? {
        store.offers.first { ["confirmed", "handover"].contains($0.status) }
            ?? store.offers.first { $0.status == "open" && $0.size >= 3 && $0.delivery?.available == true }
    }

    private var lastCompleted: MarketplaceOffer? {
        guard !store.myListings.contains(where: { ["published", "awaiting_owner_approval"].contains($0.status) }) else { return nil }
        return store.offers.first { $0.status == "completed" }
    }

    var body: some View {
        MarketPage(title: nil, topPadding: 0) {
            HStack(spacing: 12) {
                MarketWordmark()
                Spacer()
                if store.accountDeletion?.status != "pending" {
                MarketIconButton(label: "Activity", symbol: "clock") { navigation.activity = true }
                    .overlay(alignment: .topTrailing) {
                        if store.notifications.contains(where: { !$0.read }) {
                            Circle().fill(Color.lilac).frame(width: 10, height: 10).allowsHitTesting(false)
                        }
                    }
                }
                MarketIconButton(label: "Profile", symbol: "person") { navigation.profile = true }
            }
            if store.accountDeletion?.status == "pending" {
                MarketCard {
                    MarketHeading(title: "Account deletion requested")
                    Text("Your remaining deliveries need to be resolved before deletion can finish.")
                        .foregroundStyle(Color.stone)
                    Button("View your deliveries") { navigation.tab = .swaps }
                        .buttonStyle(FirstRunButtonStyle())
                    Button("Deletion status") { navigation.profile = true }.frame(minHeight: 44)
                }
            } else if let offer = active ?? lastCompleted {
                MarketplaceOfferCard(offer: offer, showHeadline: true)
                    .id(offer.id)
            } else {
                noLoop
                    .id(journeyStep)
                    .marketArrival()
            }
            if store.accountDeletion?.status != "pending", active != nil || lastCompleted != nil {
                HStack(alignment: .top, spacing: 12) {
                    tile("Wants", icon: "heart.fill", tab: .wants)
                    tile("My item", icon: "shippingbox.fill", tab: .myItem)
                }
            }
        }
        .refreshable { try? await store.refresh() }
    }

    private var publishedListing: MarketplaceListing? {
        store.myListings.first { $0.status == "published" }
    }

    private var approvalListing: MarketplaceListing? {
        store.myListings.first { $0.status == "awaiting_owner_approval" }
    }

    private var checkingListing: MarketplaceListing? {
        store.myListings.first { ["submitted", "valuating"].contains($0.status) }
    }

    private var unfinishedListing: MarketplaceListing? {
        store.myListings.first { ["draft", "needs_more_info", "rejected"].contains($0.status) }
    }

    private var journeyStep: Int {
        if store.accountWants.likes.isEmpty { return 0 }
        return publishedListing == nil ? 1 : 2
    }

    private var noLoop: some View {
        VStack(alignment: .leading, spacing: 20) {
            if store.accountWants.likes.isEmpty {
                Text("What would you like?")
                    .font(.rounded(36, .heavy, relativeTo: .largeTitle))
                    .accessibilityAddTraits(.isHeader)
                Text("Find something you’d use. Your picks save as you go.")
                    .foregroundStyle(Color.stone)
                TextField("Headphones, a board game…", text: $wantsRequest)
                    .marketField()
                    .submitLabel(.search)
                    .onSubmit { openWants(wantsRequest) }
                    .accessibilityIdentifier("home-wants-request")
                Button("Find items") { openWants(wantsRequest) }
                    .buttonStyle(FirstRunButtonStyle())
                ForEach(["Headphones for the bus", "A board game", "Something for my desk"], id: \.self) { example in
                    Button { openWants(example) } label: {
                        HStack {
                            Text(example)
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.right")
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.emerald)
                    .accessibilityLabel("Search for \(example)")
                }
            } else if let item = publishedListing {
                nextStep(title: "Your picks are on the line", message: "SWAP is looking for a courier trade for your \(item.title). We’ll show the offer here when everyone’s picks connect.", action: "Review your picks") {
                    navigation.tab = .wants
                }
            } else if let item = unfinishedListing {
                nextStep(title: "Add what you’d give", message: "Your picks are saved. Finish \(item.title) so we can look for a trade.", action: "Finish your item") {
                    navigation.tab = .myItem
                }
            } else {
                nextStep(title: "You’ve found something you like", message: "Your picks are saved. Add a photo of something you’d give in exchange.", action: "Add your item") {
                    navigation.tab = .myItem
                }
            }
            if let item = checkingListing {
                MarketCard {
                    Label("Estimating \(item.title)", systemImage: "clock")
                    Text("You can keep choosing items while we check its value.")
                        .font(.footnote).foregroundStyle(Color.stone)
                }
            }
            ForEach(store.interests.filter { $0.count > 0 }) { interest in
                MarketCard {
                    Label("\(interest.count) \(interest.count == 1 ? "person picked" : "people picked") your \(interest.listing.title)", systemImage: "heart")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Keep choosing items you’d accept. An offer appears when those picks form a courier trade.")
                        .font(.footnote).foregroundStyle(Color.stone)
                    Button("Find more items") { navigation.tab = .wants }
                        .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                }
            }
            MarketplaceJourney(step: journeyStep) { tab in navigation.tab = tab }
        }
    }

    private func openWants(_ request: String) {
        navigation.wantsRequest = nonempty(request)
        navigation.tab = .wants
    }

    private func nextStep(title: String, message: String, action: String, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.rounded(36, .heavy, relativeTo: .largeTitle))
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            Text(message)
                .foregroundStyle(Color.stone)
                .fixedSize(horizontal: false, vertical: true)
            Button(action, action: perform)
                .buttonStyle(FirstRunButtonStyle())
                .disabled(navigation.busy)
        }
    }

    private func tile(_ name: String, icon: String, tab: AppTab) -> some View {
        Button { navigation.tab = tab } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                Text(name).font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").font(.caption.weight(.bold))
            }
            .foregroundStyle(Color.ink)
            .padding(.vertical, 18)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(Color.boneDeep.opacity(0.45), in: .rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }
}

/// The highlighted stop is the next part of this trader’s swap.
private struct MarketplaceJourney: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let step: Int
    let navigate: (AppTab) -> Void
    private let names = ["Wants", "My item", "Swaps"]
    private let symbols = ["heart", "shippingbox", "arrow.triangle.2.circlepath"]
    private let destinations: [AppTab] = [.wants, .myItem, .swaps]

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(0..<3, id: \.self) { stop($0) }
                }
            } else {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(0..<3, id: \.self) { index in
                        stop(index).frame(maxWidth: .infinity)
                    }
                }
                .background(alignment: .top) {
                    Capsule().fill(Color.boneDeep).frame(height: 2)
                        .padding(.horizontal, 48).offset(y: 24)
                }
            }
        }
        .padding(.vertical, 12)
    }

    private func stop(_ index: Int) -> some View {
        Button { navigate(destinations[index]) } label: {
            VStack(spacing: 8) {
                Image(systemName: index < step ? "checkmark" : symbols[index])
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(index == step ? Color.onAccentInk : Color.ink)
                    .frame(width: 46, height: 46)
                    .background(index == step ? Color.swapGreen : Color.bone, in: .circle)
                    .overlay(Circle().strokeBorder(index == step ? Color.swapGreen : Color.boneDeep, lineWidth: 2))
                Text(names[index]).font(.footnote.weight(index == step ? .bold : .medium))
                    .foregroundStyle(index == step ? Color.ink : Color.stone)
                    .multilineTextAlignment(.center)
            }
            .padding(.vertical, 2)
            .frame(minHeight: 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(names[index])
        .accessibilityHint(index == step ? "Your next step" : "Opens \(names[index])")
    }
}

private struct MarketplaceProfile: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation
    @Environment(\.dismiss) private var dismiss
    @State private var contactName = ""
    @State private var phone = ""
    @State private var officeID = ""
    @State private var saved = false
    @State private var confirmDeletion = false
    @State private var deletionWorking = false
    @State private var deletionFailure: String?
    let exit: () -> Void

    var body: some View {
        NavigationStack {
            MarketPage(title: "Profile") {
                MarketCard {
                    MarketHeading(title: store.trader?.displayName ?? "Trader")
                    Text("Your courier details are used for your deliveries.")
                        .foregroundStyle(Color.stone)
                }
                if store.accountDeletion?.status == "pending" {
                    MarketCard {
                        MarketHeading(title: "Deletion pending")
                        Text(store.accountDeletion?.message ?? "Your remaining deliveries need to be resolved before your account can be deleted.")
                            .foregroundStyle(Color.stone)
                        Text("You can still track your deliveries and report a delivery problem from Swaps.")
                            .font(.footnote).foregroundStyle(Color.stone)
                        Button(deletionWorking ? "Checking…" : "Check deletion status") {
                            refreshDeletion()
                        }
                        .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                        .disabled(deletionWorking)
                        Button("View your deliveries") { dismiss(); navigation.tab = .swaps }
                            .buttonStyle(FirstRunButtonStyle())
                    }
                } else {
                MarketCard {
                    MarketHeading(title: "Courier details")
                    Text("Save these once. We’ll fill them in when you accept a courier trade.")
                        .font(.subheadline).foregroundStyle(Color.stone)
                    TextField("Full name", text: $contactName)
                        .textContentType(.name).marketField()
                        .accessibilityIdentifier("profile-courier-name")
                    TextField("Phone number", text: $phone)
                        .textContentType(.telephoneNumber).keyboardType(.phonePad).marketField()
                        .accessibilityIdentifier("profile-courier-phone")
                    if store.courierSettings.pickupOffices.isEmpty {
                        Text("Pickup offices will appear when courier delivery is configured for your marketplace.")
                            .font(.footnote).foregroundStyle(Color.stone)
                    } else {
                        Picker("Pickup office", selection: $officeID) {
                            Text("Choose an office").tag("")
                            ForEach(store.courierSettings.pickupOffices, id: \.officeId) { office in
                                Text(office.officeName).tag(office.officeId)
                            }
                        }
                        .tint(Color.emerald)
                        .accessibilityIdentifier("profile-courier-office")
                    }
                    if saved { Label("Courier details saved", systemImage: "checkmark.circle").foregroundStyle(Color.emerald) }
                    Button("Save courier details") {
                        guard let office = store.courierSettings.pickupOffices.first(where: { $0.officeId == officeID }) else { return }
                        navigation.run {
                            try await store.saveCourierProfile(MarketplaceCourierProfile(contactName: contactName.trimmingCharacters(in: .whitespacesAndNewlines), phone: phone.trimmingCharacters(in: .whitespacesAndNewlines), pickupOffice: office))
                            saved = true
                        }
                    }
                    .buttonStyle(FirstRunButtonStyle())
                    .disabled(navigation.busy || nonempty(contactName) == nil || nonempty(phone) == nil || officeID.isEmpty)
                }
                MarketCard {
                    MarketHeading(title: "Account")
                    Text("Deleting your account removes your profile and listings. If a delivery is underway, we’ll finish resolving it before deletion completes.")
                        .font(.footnote).foregroundStyle(Color.stone)
                    Button("Delete account", role: .destructive) { confirmDeletion = true }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("delete-account")
                        .disabled(deletionWorking)
                }
                }
                if let deletionFailure { Text(deletionFailure).foregroundStyle(Color.clay).accessibilityAddTraits(.updatesFrequently) }
                #if DEBUG
                DisclosureGroup("Developer settings") {
                    Text(store.baseURL.absoluteString).font(.footnote).textSelection(.enabled)
                    Button("Change marketplace", action: exit).frame(minHeight: 44)
                }
                #endif
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .confirmationDialog("Delete your account?", isPresented: $confirmDeletion, titleVisibility: .visible) {
                Button("Delete account", role: .destructive) {
                    deletionWorking = true
                    deletionFailure = nil
                    Task {
                        defer { deletionWorking = false }
                        do {
                            try await store.deleteAccount()
                            if store.accountDeletion?.status == "completed" { dismiss() }
                        } catch { deletionFailure = error.localizedDescription }
                    }
                }
            } message: {
                Text("Your profile and listings will be deleted. Open offers will be canceled. Any parcel already being delivered must be resolved first.")
            }
            .onAppear {
                guard let profile = store.courierSettings.profile else { return }
                contactName = profile.contactName
                phone = profile.phone
                officeID = profile.pickupOffice.officeId
            }
        }
    }
    private func refreshDeletion() {
        deletionWorking = true
        deletionFailure = nil
        Task {
            defer { deletionWorking = false }
            do {
                if store.accountDeletion?.statusUrl == nil { try await store.deleteAccount() }
                else { try await store.refreshDeletionStatus() }
                if store.accountDeletion?.status == "completed" { dismiss() }
            } catch { deletionFailure = error.localizedDescription }
        }
    }

}

struct MarketplaceActivity: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation

    var body: some View {
        MarketPage(title: "Activity") {
            if store.notifications.isEmpty {
                MarketCard { Text("New offers and valuation updates will appear here.").foregroundStyle(Color.stone) }
            }
            ForEach(store.notifications.sorted { $0.id > $1.id }) { event in
                MarketCard {
                    HStack(alignment: .firstTextBaseline) {
                        MarketHeading(title: event.title)
                        Spacer()
                        if !event.read { Circle().fill(Color.swapGreen).frame(width: 8, height: 8) }
                    }
                    if event.message != event.title { Text(event.message).foregroundStyle(Color.stone) }
                    if event.payload.listingId != nil {
                        Button("Open My item", systemImage: "arrow.right") {
                            navigation.activity = false
                            navigation.tab = .myItem
                        }
                        .buttonStyle(ChunkyButtonStyle(kind: .secondary, height: 40))
                    } else if event.payload.offerId != nil {
                        Button("Open Swaps", systemImage: "arrow.right") {
                            navigation.activity = false
                            navigation.tab = .swaps
                        }
                        .buttonStyle(ChunkyButtonStyle(kind: .secondary, height: 40))
                    }
                    if let date = marketDate(event.createdAt) {
                        Text(date.formatted(.dateTime.month().day().hour().minute()))
                            .font(.caption)
                            .foregroundStyle(Color.stone)
                    }
                }
            }
            if store.notifications.contains(where: { !$0.read }) {
                Button("Mark all as read") { navigation.run { try await store.markNotificationsRead() } }
                    .buttonStyle(.chunkySecondary)
            }
        }
        .refreshable { try? await store.refresh() }
        .presentationDragIndicator(.visible)
    }
}

func marketDate(_ raw: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: raw) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: raw)
}

func presentItem(id: String, owner: String, title: String, category: String) -> Item? {
    guard let id = UUID(uuidString: id), let owner = UUID(uuidString: owner) else { return nil }
    return Item(id: id, ownerID: owner, title: title, category: ItemCategory(rawValue: category) ?? .other)
}
