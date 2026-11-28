import SwiftUI
import SwapCore

struct MarketplaceDiscover: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation
    @State private var query = ""
    @State private var category: String?
    @State private var details: MarketplaceListing?

    @State private var matches: [MarketplaceListing] = []
    @State private var matchCursor: String?
    @State private var searchPending = false
    @State private var searchError: String?

    private struct Filter: Equatable {
        let query: String?
        let category: String?
        var isActive: Bool { query != nil || category != nil }
    }

    private var filter: Filter { Filter(query: nonempty(String(query.prefix(80))), category: category) }
    private var results: [MarketplaceListing] { filter.isActive ? matches : store.discover }
    private var hasMore: Bool { filter.isActive ? matchCursor != nil : store.hasMoreDiscover }

    var body: some View {
        MarketPage(title: "Discover", subtitle: "Pick the things you’d take in a swap.") {
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("Search items", text: $query).textInputAutocapitalization(.never)
            }
            .marketField()
            .accessibilityIdentifier("market-discover-search")
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    categoryButton("All", value: nil)
                    ForEach(ItemCategory.allCases) { item in categoryButton(item.title, value: item.rawValue) }
                }
                .padding(1)
            }
            .scrollIndicators(.hidden)
            if let listing = store.listingForWants(choosing: navigation.wantsListingID) {
                Text("Picking for \(listing.title)").font(.footnote.weight(.semibold)).foregroundStyle(Color.stone)
            }
            if searchPending {
                ProgressView("Searching…")
            } else if let searchError {
                MarketCard { Text(searchError).foregroundStyle(Color.clay) }
            } else if results.isEmpty {
                MarketCard {
                    MarketHeading(title: query.isEmpty && category == nil ? "No items yet" : "No results")
                    Text("Published items from other traders appear here.").foregroundStyle(Color.stone)
                }
            }
            ForEach(results) { item in
                MarketCard {
                    Button { details = item } label: {
                        MarketplaceDiscoverRow(listing: item)
                    }
                    .buttonStyle(.plain)
                    MarketplacePickButton(listing: item)
                }
            }
            if hasMore {
                Button("Load more items") {
                    let current = filter
                    navigation.run {
                        if current.isActive { await search(current, after: matchCursor) }
                        else { try await store.loadMoreDiscover() }
                    }
                }
                .buttonStyle(.chunkySecondary)
                .disabled(navigation.busy)
            }
        }
        .task(id: filter) {
            let current = filter
            matches = []
            matchCursor = nil
            searchError = nil
            searchPending = current.isActive
            guard current.isActive else { return }
            do { try await Task.sleep(for: .milliseconds(240)) }
            catch { return }
            await search(current, after: nil)
        }
        .refreshable {
            let current = filter
            if current.isActive { await search(current, after: nil) }
            else { try? await store.refresh() }
        }
        .sheet(item: $details) { item in
            MarketPage(title: item.title) {
                MarketCard {
                    MarketplaceThumbnail(path: item.marketPhoto, category: item.category, size: 88)
                    Text("From \(item.owner.displayName)").font(.headline)
                    if item.owner.isTest { Text("Test participant").padding(6).background(Color.lilac, in: .capsule).foregroundStyle(Color.onAccentInk) }
                    if let description = nonempty(item.description) { Text(description) }
                    if let value = item.estimatedValue {
                        Label("Estimated value \(value.formatted)", systemImage: "tag").foregroundStyle(Color.stone)
                    }
                    ForEach(Array(item.declaredDefects.enumerated()), id: \.offset) { _, defect in
                        Label(defect.description, systemImage: "exclamationmark.circle").foregroundStyle(Color.stone)
                    }
                    MarketplacePickButton(listing: item)
                }
            }
            .presentationDragIndicator(.visible)
        }
    }

    private func search(_ current: Filter, after cursor: String?) async {
        do {
            let page = try await store.client.discover(cursor: cursor, query: current.query, category: current.category)
            guard current == filter, !Task.isCancelled else { return }
            if cursor == nil {
                matches = page.items
            } else {
                let known = Set(matches.map(\.id))
                matches += page.items.filter { !known.contains($0.id) }
            }
            matchCursor = page.nextCursor
            searchError = nil
        } catch {
            guard current == filter, !Task.isCancelled else { return }
            searchError = error.localizedDescription
        }
        searchPending = false
    }

    private func categoryButton(_ label: String, value: String?) -> some View {
        Button { category = value } label: {
            Text(label).font(.rounded(14, .heavy))
                .padding(.horizontal, 13).padding(.vertical, 9)
                .foregroundStyle(category == value ? Color.onAccentInk : Color.ink)
                .background(category == value ? Color.lilac : Color.card, in: .capsule)
                .overlay(Capsule().strokeBorder(Color.ink, lineWidth: 1.2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(category == value ? .isSelected : [])
    }
}

private struct MarketplaceDiscoverRow: View {
    let listing: MarketplaceListing

    var body: some View {
        HStack(spacing: 12) {
            MarketplaceThumbnail(path: listing.marketPhoto, category: listing.category, size: 58)
            VStack(alignment: .leading, spacing: 5) {
                Text(listing.title).font(.rounded(19, .heavy, relativeTo: .headline))
                Text(listing.owner.displayName).font(.subheadline).foregroundStyle(Color.stone)
                if let value = listing.estimatedValue {
                    Text("Estimated \(value.formatted)").font(.footnote).foregroundStyle(Color.stone)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").fontWeight(.semibold).foregroundStyle(Color.stone)
        }
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .combine)
    }
}

private struct MarketplacePickButton: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation
    let listing: MarketplaceListing

    var body: some View {
        if let offered = store.listingForWants(choosing: navigation.wantsListingID) {
            let likes = offered.wants?.likes ?? []
            let picked = likes.contains(listing.id)
            Button {
                navigation.run {
                    let next = picked ? likes.filter { $0 != listing.id } : likes + [listing.id]
                    try await store.setWants(listingID: offered.id, likes: next, request: offered.wants?.request ?? "")
                }
            } label: {
                Label(picked ? "Picked" : "I’d take it", systemImage: picked ? "heart.fill" : "heart")
            }
            .buttonStyle(ChunkyButtonStyle(kind: picked ? .secondary : .primary, height: 42))
            .disabled(navigation.busy)
            .accessibilityLabel(picked ? "Remove \(listing.title) from wants" : "Pick \(listing.title)")
        } else {
            Button("Offer an item to start picking") { navigation.tab = .myItem }
                .buttonStyle(.chunkySecondary)
        }
    }
}

private struct MarketplaceWantsCandidate: WantsListing {
    let id: UUID
    let listing: MarketplaceListing

    init?(_ listing: MarketplaceListing) {
        guard listing.status == "published", let id = UUID(uuidString: listing.id) else { return nil }
        self.id = id
        self.listing = listing
    }

    var title: String { listing.title }
    var details: String { listing.publishedDescription ?? listing.description }
    var category: ItemCategory { ItemCategory(rawValue: listing.category) ?? .other }
}

struct MarketplaceWantsScreen: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation
    @Environment(SwapIntelligence.self) private var ai
    @State private var request = ""
    @State private var rank: [String] = []
    @State private var loadedListingID: String?
    @State private var edited = false
    @State private var searchID: UUID?
    @State private var suggestions: [Suggestion]?

    private let maxPicks = 50

    private var offered: MarketplaceListing? { store.listingForWants(choosing: navigation.wantsListingID) }

    private var candidates: [MarketplaceWantsCandidate] {
        let picked = Set(rank)
        return store.discover
            .filter { $0.owner.id != store.trader?.id && !picked.contains($0.id) }
            .compactMap(MarketplaceWantsCandidate.init)
    }

    var body: some View {
        MarketPage(title: "Wants", subtitle: "Rank the items you’d take for each listing.") {
            if let offered {
                MarketCard {
                    MarketHeading(title: "Your offer")
                    Picker("What you’re offering", selection: Binding(
                        get: { offered.id }, set: { navigation.wantsListingID = $0 }
                    )) {
                        ForEach(store.wantListings) { item in Text(item.title).tag(item.id) }
                    }
                    .tint(Color.emerald)
                    TextField("What would you like? (optional)", text: $request, axis: .vertical)
                        .lineLimit(2...4).marketField()
                        .accessibilityIdentifier("market-wants-request")
                        .onChange(of: request) { _, new in
                            clearSuggestions()
                            if new != (offered.wants?.request ?? "") { edited = true }
                        }
                    Button("Suggest items") {
                        suggestions = nil
                        searchID = UUID()
                    }
                    .buttonStyle(.chunkySecondary)
                    .disabled(searchID != nil || nonempty(request) == nil || request.count > 500 || rank.count >= maxPicks)
                }
                suggestionsSection
                if rank.isEmpty {
                    MarketCard {
                        MarketHeading(title: "Nothing picked yet")
                        Text("Open Discover to add your first pick.").foregroundStyle(Color.stone)
                    }
                }
                ForEach(Array(rank.enumerated()), id: \.element) { index, id in
                    rankedItem(id: id, index: index)
                }
                if edited {
                    Button("Save wants") {
                        navigation.run {
                            try await store.setWants(listingID: offered.id, likes: rank, request: request)
                            edited = false
                        }
                    }
                    .buttonStyle(.chunky)
                    .disabled(navigation.busy || request.count > 500)
                }
                Button("Browse items") { navigation.tab = .discover }.buttonStyle(.chunkySecondary)
            } else {
                MarketCard {
                    MarketHeading(title: "Offer something first")
                    Button("My item") { navigation.tab = .myItem }.buttonStyle(.chunky)
                }
            }
        }
        .task(id: searchID) {
            guard let ticket = searchID else { return }
            await suggest(ticket: ticket)
        }
        .onAppear { loadFromServer(); ai.prewarm() }
        .onDisappear { clearSuggestions() }
        .onChange(of: offered?.id) { _, _ in
            clearSuggestions()
            loadFromServer()
        }
        .onChange(of: offered?.wants?.likes) { _, _ in if !edited { loadFromServer() } }
        .onChange(of: offered?.wants?.request) { _, _ in if !edited { loadFromServer() } }
    }

    @ViewBuilder private var suggestionsSection: some View {
        if searchID != nil {
            MarketCard { ProgressView("Reading the listings…") }
        } else if let suggestions {
            let byID = Dictionary(candidates.map { ($0.id, $0.listing) }, uniquingKeysWith: { first, _ in first })
            let available = suggestions.filter { byID[$0.itemID] != nil }
            MarketCard {
                MarketHeading(title: "Suggestions")
                if available.isEmpty {
                    Text("No suggestions left among items loaded in Discover.").foregroundStyle(Color.stone)
                } else {
                    Text("Based on items loaded in Discover. Add any you’d take, then save your wants.")
                        .font(.footnote).foregroundStyle(Color.stone)
                }
            }
            ForEach(available) { suggestion in
                if let listing = byID[suggestion.itemID] {
                    MarketCard {
                        MarketplaceDiscoverRow(listing: listing)
                        if listing.owner.isTest {
                            Text("Test participant").font(.caption).foregroundStyle(Color.stone)
                        }
                        Text(suggestion.reason).font(.footnote).foregroundStyle(Color.stone)
                        Button("Add to picks") {
                            guard rank.count < maxPicks, !rank.contains(listing.id) else { return }
                            rank.append(listing.id)
                            edited = true
                        }
                        .buttonStyle(.chunkySecondary)
                        .disabled(navigation.busy || rank.count >= maxPicks)
                        .accessibilityLabel("Add \(listing.title) to picks")
                    }
                }
            }
        }
    }

    private func suggest(ticket: UUID) async {
        guard let offerID = offered?.id, let text = nonempty(request) else {
            clearSuggestions()
            return
        }
        let result = await ai.suggestions(for: text, matching: candidates)
        guard !Task.isCancelled, searchID == ticket, offered?.id == offerID, nonempty(request) == text else { return }
        suggestions = result
        searchID = nil
    }

    private func clearSuggestions() {
        searchID = nil
        suggestions = nil
    }

    private func rankedItem(id: String, index: Int) -> some View {
        let item = store.discover.first { $0.id == id }
        return MarketCard {
            HStack(alignment: .center, spacing: 10) {
                MarketplaceThumbnail(path: item?.marketPhoto, category: item?.category ?? "other", tone: .lilac, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    if let item { Text(item.title).font(.rounded(17, .heavy, relativeTo: .headline)) }
                    else { Text("Saved item").font(.rounded(17, .heavy, relativeTo: .headline)) }
                    Text(index == 0 ? "First choice" : "Choice \(index + 1)").font(.caption).foregroundStyle(Color.stone)
                }
                Spacer(minLength: 0)
                Menu {
                    if index > 0 { Button("Move up", systemImage: "arrow.up") { move(from: index, to: index - 1) } }
                    if index + 1 < rank.count { Button("Move down", systemImage: "arrow.down") { move(from: index, to: index + 1) } }
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        rank.removeAll { $0 == id }
                        edited = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Change ranking for \(item?.title ?? "saved item")")
            }
        }
    }

    private func loadFromServer() {
        let sameListing = loadedListingID == offered?.id
        if sameListing && edited { return }
        loadedListingID = offered?.id
        request = offered?.wants?.request ?? ""
        rank = offered?.wants?.likes ?? []
        edited = false
    }

    private func move(from: Int, to: Int) {
        rank.swapAt(from, to)
        edited = true
    }
}

extension MarketplaceStore {
    var wantListings: [MarketplaceListing] {
        myListings.filter { ["published", "draft", "awaiting_owner_approval", "needs_more_info"].contains($0.status) }
    }

    func listingForWants(choosing id: String?) -> MarketplaceListing? {
        wantListings.first { $0.id == id } ?? wantListings.first { $0.status == "published" } ?? wantListings.first
    }
}
