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
                tile("You’d take", icon: "heart.fill", tone: .lilac, tab: .wants)
                tile("Discover", icon: "square.grid.2x2.fill", tone: .bone, tab: .discover)
            }
        }
        .refreshable { try? await store.refresh() }
    }

    private var noLoop: some View {
        let item = store.myListings.first { $0.status == "published" }
        return VStack(alignment: .leading, spacing: 16) {
            Text("No loop yet")
                .font(.rounded(38, .heavy, relativeTo: .largeTitle))
                .accessibilityAddTraits(.isHeader)
            Text(item.map { "Your \($0.title) is on the line. A loop opens when picks connect." } ?? "Offer an item and pick what you’d take.")
                .foregroundStyle(Color.stone)
            MarketCard {
                MarketHeading(title: "Planned line")
                LoopStubMap(
                    mine: item.flatMap { presentItem(id: $0.id, owner: $0.owner.id, title: $0.title, category: $0.category) },
                    suggestion: nil
                )
                .padding(.horizontal, -18)
            }
            MarketCard {
                if item != nil {
                    MarketHeading(title: "Find your next swap")
                    Text("Add items you’d genuinely take. Offers appear when everyone’s picks connect.")
                        .foregroundStyle(Color.stone)
                    HStack {
                        Button("Find my swap") {
                            navigation.run { try await store.refreshOffers() }
                        }
                        .buttonStyle(.chunkySecondary)
                        Button("Pick items") { navigation.tab = .discover }.buttonStyle(.chunky)
                    }
                    .disabled(navigation.busy)
                } else if store.myListings.contains(where: { $0.status == "awaiting_owner_approval" }) {
                    MarketHeading(title: "Your estimate is ready")
                    Button("Review estimate") { navigation.tab = .myItem }.buttonStyle(.chunky)
                } else {
                    MarketHeading(title: "Put an item on the line")
                    Button("My item") { navigation.tab = .myItem }.buttonStyle(.chunky)
                }
            }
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
