import SwiftUI
import SwapCore

@MainActor @Observable
final class MarketplaceNavigation {
    var tab: AppTab = .home
    var offerID: String?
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
        TabView(selection: $navigation.tab) {
            Tab("Home", systemImage: "point.topleft.down.to.point.bottomright.curvepath", value: AppTab.home) {
                MarketplaceHome()
            }
            Tab("Discover", systemImage: "square.grid.2x2", value: AppTab.discover) {
                MarketplaceDiscover()
            }
            Tab("Swaps", systemImage: "arrow.triangle.2.circlepath", value: AppTab.swaps) {
                MarketplaceSwaps()
            }
            .badge(store.offers.filter { $0.status == "open" && $0.you.decision == "pending" }.count)
            Tab("My item", systemImage: "shippingbox", value: AppTab.myItem) {
                MarketplaceListings()
            }
            Tab("Wants", systemImage: "heart", value: AppTab.wants) {
                MarketplaceWantsScreen()
            }
        }
        .tint(Color.emerald)
        .environment(navigation)
        .safeAreaInset(edge: .top, spacing: 0) {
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
            MarketPage(title: "Profile") {
                MarketCard {
                    MarketHeading(title: store.trader?.displayName ?? "Trader")
                    Text(store.baseURL.absoluteString)
                        .font(.subheadline)
                        .foregroundStyle(Color.stone)
                        .textSelection(.enabled)
                }
                Button("Change server", action: exit).buttonStyle(.chunkySecondary)
            }
            .presentationDragIndicator(.visible)
        }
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

    private var active: MarketplaceOffer? {
        store.offers.first { ["confirmed", "handover"].contains($0.status) }
            ?? store.offers.first { $0.status == "open" }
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
                MarketIconButton(label: "Activity", symbol: "clock") { navigation.activity = true }
                    .overlay(alignment: .topTrailing) {
                        if store.notifications.contains(where: { !$0.read }) {
                            Circle().fill(Color.lilac).frame(width: 10, height: 10).allowsHitTesting(false)
                        }
                    }
                MarketIconButton(label: "Profile", symbol: "person") { navigation.profile = true }
            }
            if let offer = active ?? lastCompleted {
                MarketplaceOfferCard(offer: offer, showHeadline: true)
                    .id(offer.id)
            } else {
                noLoop
            }
            HStack(alignment: .top, spacing: 12) {
                tile("Wants", icon: "heart.fill", tone: .lilac, tab: .wants)
                tile("Discover", icon: "square.grid.2x2.fill", tone: .bone, tab: .discover)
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

    private var noLoop: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let item = approvalListing {
                nextStep(title: "Your estimate is ready", message: "Review the checks for \(item.title). You decide whether to publish it.", action: "Review estimate") {
                    navigation.tab = .myItem
                }
            } else if let item = publishedListing {
                if item.wants?.likes.isEmpty != false {
                    nextStep(title: "Choose what you’d take", message: "Your \(item.title) is published. Open Wants to choose the items you’d accept in exchange.", action: "Choose items") {
                        navigation.wantsListingID = item.id
                        navigation.tab = .wants
                    }
                } else {
                    nextStep(title: "Ready to find a swap", message: "Your item and picks are ready. Check Swaps for offers and review one before accepting.", action: "Find my swap") {
                        navigation.run { try await store.refreshOffers(); navigation.tab = .swaps }
                    }
                }
                MarketCard {
                    MarketHeading(title: "Your item")
                    Text(item.title).font(.headline)
                    Button("Review your picks") {
                        navigation.wantsListingID = item.id
                        navigation.tab = .wants
                    }
                    .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                }
            } else if let item = checkingListing {
                nextStep(title: "We’re checking your item", message: "The photos and details for \(item.title) are being checked. You’ll review the estimate before it goes live.", action: "View item status") {
                    navigation.tab = .myItem
                }
            } else if let item = unfinishedListing {
                nextStep(title: item.status == "draft" ? "Finish your item" : "Your item needs attention", message: "Open My item to review \(item.title) and complete the details before publishing.", action: "Open My item") {
                    navigation.tab = .myItem
                }
            } else {
                nextStep(title: "Start your first swap", message: "Add something you’d like to give. Then choose the items you’d take in exchange.", action: "Offer an item") {
                    navigation.tab = .myItem
                }
            }
            MarketCard {
                MarketHeading(title: "Where to go")
                Text("My item holds what you’re offering. Wants helps you choose and rank what you’d take. Swaps holds your offers and handover details.")
                    .foregroundStyle(Color.stone)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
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

    private func tile(_ name: String, icon: String, tone: Sticker.Tone, tab: AppTab) -> some View {
        Button { navigation.tab = tab } label: {
            MarketCard {
                Sticker(item: nil, symbol: icon, tone: tone, size: 40)
                HStack {
                    Text(name).font(.rounded(16, .heavy))
                    Spacer()
                    Image(systemName: "arrow.right").fontWeight(.bold)
                }
            }
            .foregroundStyle(Color.ink)
        }
        .buttonStyle(.plain)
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
