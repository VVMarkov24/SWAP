import SwiftUI
import SwapCore

/// Compatibility destination for routes saved before discovery moved into Wants.
struct MarketplaceDiscover: View {
    var body: some View { MarketplaceWantsScreen() }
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

private struct PendingMarketplacePick {
    let listing: MarketplaceListing
}

struct MarketplaceWantsScreen: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation
    @Environment(SwapIntelligence.self) private var ai
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var requestFocused: Bool
    @State private var request = ""
    @State private var rank: [String] = []
    @State private var loadedListingID: String?
    @State private var edited = false
    @State private var searchID: UUID?
    @State private var suggestions: [Suggestion]?
    @State private var searchError: String?
    @State private var submittedRequest: String?
    @State private var details: MarketplaceListing?
    @State private var pendingPick: PendingMarketplacePick?
    @State private var savedDetails: [String: MarketplaceListing] = [:]
    @State private var mysteryID: UUID?
    @State private var mystery: MarketplaceListing?
    @State private var mysteryMessage: String?

    private let maxPicks = 50
    private let examples = ["Headphones for the bus", "A board game", "Something for my desk"]
    private var offered: MarketplaceListing? { store.listingForWants(choosing: navigation.wantsListingID) }
    private var candidates: [MarketplaceWantsCandidate] {
        let picked = Set(rank)
        return store.discover.filter { $0.owner.id != store.trader?.id && !picked.contains($0.id) }
            .compactMap(MarketplaceWantsCandidate.init)
    }
    private var knownListings: [String: MarketplaceListing] {
        Dictionary((Array(savedDetails.values) + store.discover).map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    var body: some View {
        MarketPage(title: "Wants", subtitle: "Tell us what you’d like. See items that fit.") {
            searchCard
            suggestionsSection
            mysteryCard
            savedPicks
            if offered == nil && !rank.isEmpty {
                MarketCard {
                    MarketHeading(title: "Your picks are ready")
                    Text("Add something you’d give so SWAP can look for a trade.")
                        .foregroundStyle(Color.stone)
                    Button("Add your item") { navigation.tab = .myItem }
                        .buttonStyle(FirstRunButtonStyle())
                }
            }
        }
        .task(id: searchID) {
            guard let ticket = searchID else { return }
            await suggest(ticket: ticket)
        }
        .task(id: mysteryID) {
            guard let ticket = mysteryID else { return }
            await revealMystery(ticket: ticket)
        }
        .task(id: rank) { await loadSavedDetails() }
        .onAppear {
            loadFromServer()
            ai.prewarm()
            if let initialRequest = navigation.wantsRequest {
                navigation.wantsRequest = nil
                request = initialRequest
                startSearch()
            }
        }
        .onDisappear {
            if request != store.accountWants.request { persistWants() }
            clearSearch()
            mysteryID = nil
        }
        .onChange(of: offered?.id) { _, _ in
            clearSearch()
            pendingPick = nil
            details = nil
            mysteryID = nil
            mystery = nil
            mysteryMessage = nil
            loadFromServer()
        }
        .onChange(of: store.accountWants.likes) { _, _ in loadFromServer() }
        .onChange(of: store.accountWants.request) { _, _ in loadFromServer() }
        .task(id: request) {
            guard loadedListingID == "account", request != store.accountWants.request, request.count <= 500 else { return }
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard !Task.isCancelled else { return }
            persistWants()
        }
        .sheet(item: $details, onDismiss: commitPendingPick) { listing in
            listingDetails(listing)
        }
        .sheet(item: $mystery, onDismiss: commitPendingPick) { listing in
            listingDetails(listing, isMystery: true)
        }
    }

    private var searchCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 8) {
                TextField("What would you like?", text: $request, axis: .vertical)
                    .lineLimit(2...4)
                    .focused($requestFocused)
                    .accessibilityIdentifier("market-wants-request")
                    .onChange(of: request) { _, new in
                        if nonempty(new) != submittedRequest { clearSearch() }
                        if new != store.accountWants.request { edited = true }
                    }
                if !request.isEmpty {
                    Button {
                        request = ""
                        requestFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.stone)
                    .accessibilityLabel("Clear search")
                }
            }
            .marketField()
            Button("Suggest items") { startSearch() }
                .buttonStyle(FirstRunButtonStyle())
                .disabled(searchID != nil || nonempty(request) == nil || request.count > 500)
            if nonempty(request) == nil {
                Text("Try an example search").font(.subheadline.weight(.semibold))
                ForEach(examples, id: \.self) { example in
                    Button {
                        request = example
                        startSearch()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.turn.down.right").font(.footnote.weight(.semibold))
                            Text(example).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.emerald)
                    .accessibilityLabel("Search for \(example)")
                }
            }
        }
    }

    @ViewBuilder private var suggestionsSection: some View {
        if searchID != nil {
            MarketCard { ProgressView("Reading the listings…") }
        } else if let error = searchError {
            MarketCard {
                Text(error).foregroundStyle(Color.clay)
                Button("Try search again") { startSearch() }
                    .buttonStyle(FirstRunButtonStyle(kind: .secondary))
            }
        } else if let suggestions {
            let byID = Dictionary(candidates.map { ($0.id, $0.listing) }, uniquingKeysWith: { first, _ in first })
            let available = suggestions.filter { byID[$0.itemID] != nil }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Capsule().fill(Color.swapGreen).frame(width: 24, height: 4)
                    MarketHeading(title: available.isEmpty ? "No matches yet" : "Items for you")
                }
                Text(available.isEmpty ? "Try a different description or an example search." : "Open an item to check its details. Your picks save automatically.")
                    .foregroundStyle(Color.stone)
            }
            ForEach(Array(available.enumerated()), id: \.element.id) { index, suggestion in
                if let listing = byID[suggestion.itemID] {
                    MarketPaper {
                        Button { details = listing } label: { MarketplaceWantsRow(listing: listing) }
                            .buttonStyle(.plain)
                        Text(suggestion.reason).font(.footnote).foregroundStyle(Color.stone)
                        addButton(for: listing)
                    }
                    .marketArrival(order: index)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity, removal: .offset(x: -12).combined(with: .opacity)))
                }
            }
            if store.hasMoreDiscover {
                MarketCard {
                    Text("This search has checked the items loaded so far. More published items are available.")
                        .font(.footnote).foregroundStyle(Color.stone)
                    Button("Search more items") { startSearch(loadMore: true) }
                        .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                }
            }
        }
    }

    @ViewBuilder private var mysteryCard: some View {
        MarketPaper {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "gift")
                    .font(.system(size: 27, weight: .medium))
                    .foregroundStyle(Color.emerald)
                    .frame(width: 58, height: 58)
                    .background(Color.bone, in: .rect(cornerRadius: 18))
                    .rotationEffect(.degrees(-7))
                    .accessibilityHidden(true)
                MarketHeading(title: "Mystery gift")
                Spacer(minLength: 0)
            }
            if let offered, offered.status == "published", let value = offered.estimatedValue {
                Text("Reveal a surprise from another trader near your item’s estimated value of \(value.formatted). You’ll see the item before choosing it.")
                    .foregroundStyle(Color.stone)
                if let mysteryMessage { Text(mysteryMessage).font(.footnote).foregroundStyle(Color.stone) }
                Button(mysteryID == nil ? "Reveal a mystery item" : "Looking for a mystery item…") {
                    mysteryMessage = nil
                    requestFocused = false
                    mysteryID = UUID()
                }
                .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                .disabled(mysteryID != nil || searchID != nil || navigation.busy)
            } else {
                Text("Publish an item with an estimate to reveal a surprise at a similar value.")
                    .foregroundStyle(Color.stone)
                Button("Open My item") { navigation.tab = .myItem }
                    .buttonStyle(FirstRunButtonStyle(kind: .secondary))
            }
        }
    }

    private var savedPicks: some View {
        Group {
            MarketCard {
                MarketHeading(title: "Your picks")
                if store.wantsSaving {
                    ProgressView("Saving your picks…").font(.footnote)
                } else if let error = store.wantsSaveError {
                    Text(error).font(.footnote).foregroundStyle(Color.clay)
                    Button("Try saving again") { store.retrySavingWants() }
                        .frame(minHeight: 44)
                } else if !rank.isEmpty {
                    Label("Saved", systemImage: "checkmark").font(.footnote).foregroundStyle(Color.stone)
                }
                if rank.isEmpty {
                    Text("Nothing picked yet").font(.subheadline.weight(.semibold))
                    Text("Search above and add an item you’d take.")
                        .foregroundStyle(Color.stone)
                        .accessibilityIdentifier("market-wants-empty")
                }
            }
            ForEach(Array(rank.enumerated()), id: \.element) { index, id in
                rankedItem(id: id, index: index)
                    .transition(reduceMotion ? .opacity : .offset(x: 14).combined(with: .opacity))
            }

        }
    }

    private func rankedItem(id: String, index: Int) -> some View {
        let item = knownListings[id]
        return MarketCard {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    if let item { details = item }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item?.title ?? "Saved item").font(.rounded(17, .heavy, relativeTo: .headline))
                        Text(index == 0 ? "First choice" : "Choice \(index + 1)").font(.caption)
                        if let item { MarketplaceEstimateLine(listing: item) }
                    }
                    .foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disabled(item == nil)
                Menu {
                    if index > 0 { Button("Move up", systemImage: "arrow.up") { move(from: index, to: index - 1) } }
                    if index + 1 < rank.count { Button("Move down", systemImage: "arrow.down") { move(from: index, to: index + 1) } }
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        withMotion(Motion.snappy) {
                            rank.removeAll { $0 == id }
                            edited = true
                        }
                        persistWants()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Change ranking for \(item?.title ?? "saved item")")
            }
        }
    }

    private func addButton(for listing: MarketplaceListing) -> some View {
        Button("Add to picks") { addPick(listing) }
            .buttonStyle(FirstRunButtonStyle(kind: .secondary))
            .disabled(rank.count >= maxPicks || rank.contains(listing.id) || listing.status != "published")
            .accessibilityLabel("Add \(listing.title) to picks")
    }

    private func listingDetails(_ listing: MarketplaceListing, isMystery: Bool = false) -> some View {
        MarketplaceWantsDetail(listing: listing, isMystery: isMystery,
                               picked: rank.contains(listing.id), hasOffer: true, canPick: rank.count < maxPicks,
                               onPick: {
                                   pendingPick = PendingMarketplacePick(listing: listing)
                               }, onOffer: { details = nil; mystery = nil; navigation.tab = .myItem })
    }

    private func commitPendingPick() {
        guard let pick = pendingPick else { return }
        pendingPick = nil
        addPick(pick.listing)
    }

    private func addPick(_ listing: MarketplaceListing) {
        guard listing.status == "published", listing.owner.id != store.trader?.id,
              !rank.contains(listing.id), rank.count < maxPicks else { return }
        withMotion(Motion.snappy) {
            savedDetails[listing.id] = listing
            rank.append(listing.id)
            edited = true
        }
        persistWants()
    }

    private func persistWants() {
        guard request.count <= 500 else { return }
        store.saveWants(likes: rank, request: request)
        edited = false
    }

    @State private var shouldLoadMore = false
    private func startSearch(loadMore: Bool = false) {
        guard nonempty(request) != nil, searchID == nil else { return }
        requestFocused = false
        persistWants()
        submittedRequest = nonempty(request)
        shouldLoadMore = loadMore
        suggestions = nil
        searchError = nil
        searchID = UUID()
    }

    private func suggest(ticket: UUID) async {
        guard let text = nonempty(request) else { clearSearch(); return }
        let offerID = offered?.id
        do {
            if shouldLoadMore { try await store.loadMoreDiscover() }
            guard !Task.isCancelled, searchID == ticket else { return }
            let result = await ai.suggestions(for: text, matching: candidates)
            guard !Task.isCancelled, searchID == ticket, offered?.id == offerID, nonempty(request) == text else { return }
            withMotion(Motion.snappy) {
                suggestions = result
                searchID = nil
            }
        } catch {
            guard !Task.isCancelled, searchID == ticket else { return }
            searchError = error.localizedDescription
            searchID = nil
        }
    }

    private func revealMystery(ticket: UUID) async {
        guard let offered, offered.status == "published" else { mysteryID = nil; return }
        do {
            var found = store.mysteryListing(for: offered, excluding: Set(rank))
            for _ in 0..<3 where found == nil && store.hasMoreDiscover {
                try await store.loadMoreDiscover()
                guard !Task.isCancelled, mysteryID == ticket, self.offered?.id == offered.id else { return }
                found = store.mysteryListing(for: offered, excluding: Set(rank))
            }
            guard !Task.isCancelled, mysteryID == ticket, self.offered?.id == offered.id else { return }
            mysteryID = nil
            if let found { mystery = found }
            else { mysteryMessage = store.hasMoreDiscover ? "No similar-value item found in the checked items. Try another reveal to check more." : "No similar-value item is available right now. Try again as new items are published." }
        } catch {
            guard !Task.isCancelled, mysteryID == ticket else { return }
            mysteryID = nil
            mysteryMessage = error.localizedDescription
        }
    }

    private func clearSearch() {
        searchID = nil
        suggestions = nil
        searchError = nil
        submittedRequest = nil
    }

    private func loadFromServer() {
        loadedListingID = "account"
        request = store.accountWants.request
        rank = store.accountWants.likes
        edited = false
    }

    private func loadSavedDetails() async {
        let listingID = offered?.id
        for id in rank where knownListings[id] == nil {
            guard !Task.isCancelled, offered?.id == listingID else { return }
            if let listing = try? await store.client.listing(id: id) {
                guard !Task.isCancelled, offered?.id == listingID else { return }
                savedDetails[id] = listing
            }
        }
    }

    private func move(from: Int, to: Int) {
        withMotion(Motion.snappy) {
            rank.swapAt(from, to)
            edited = true
        }
        persistWants()
    }
}

private struct MarketplaceWantsRow: View {
    let listing: MarketplaceListing

    var body: some View {
        HStack(spacing: 12) {
            MarketplaceThumbnail(path: listing.marketPhoto, category: listing.category, title: listing.title, size: 58)
            VStack(alignment: .leading, spacing: 5) {
                Text(listing.title).font(.rounded(19, .heavy, relativeTo: .headline))
                Text(listing.owner.displayName).font(.subheadline).foregroundStyle(Color.stone)
                MarketplaceEstimateLine(listing: listing)
                if listing.owner.isTest { Text("Test participant").font(.caption).foregroundStyle(Color.stone) }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").fontWeight(.semibold).foregroundStyle(Color.stone)
        }
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .combine)
    }
}

private struct MarketplaceEstimateLine: View {
    let listing: MarketplaceListing

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(listing.estimatedValue.map { "Estimated \($0.formatted)" } ?? "Estimate unavailable")
            if let value = listing.estimatedValue { Text(value.basisSummary).font(.caption) }
        }
        .font(.footnote).foregroundStyle(Color.stone)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MarketplaceWantsDetail: View {
    @Environment(\.dismiss) private var dismiss
    let listing: MarketplaceListing
    var isMystery = false
    let picked: Bool
    let hasOffer: Bool
    let canPick: Bool
    let onPick: () -> Void
    let onOffer: () -> Void
    @State private var report = false
    @State private var added = false

    var body: some View {
        NavigationStack {
            MarketPage(title: nil) {
                MarketCard {
                    HStack(alignment: .top, spacing: 14) {
                        MarketplaceThumbnail(path: listing.marketPhoto, category: listing.category, title: listing.title, size: 64)
                            .modifier(MysteryItemEntrance(enabled: isMystery))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(listing.title)
                                .font(.rounded(25, .heavy, relativeTo: .title2))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)
                            Text(isMystery ? "Mystery gift · From \(listing.owner.displayName)" : "From \(listing.owner.displayName)")
                                .font(.subheadline.weight(.semibold))
                            if listing.owner.isTest { Text("Test participant").font(.caption).foregroundStyle(Color.stone) }
                            MarketplaceEstimateLine(listing: listing)
                        }
                    }
                    if !listing.declaredDefects.isEmpty {
                        Text("Known defects")
                            .font(.subheadline.weight(.semibold))
                        ForEach(Array(listing.declaredDefects.enumerated()), id: \.offset) { _, defect in
                            Label(defect.description, systemImage: "exclamationmark.circle").foregroundStyle(Color.stone)
                        }
                    }
                    if canPick {
                        Button(added || picked ? "In your picks" : "Add to picks") {
                            onPick()
                            added = true
                        }
                        .buttonStyle(FirstRunButtonStyle())
                        .disabled(added || picked || listing.status != "published")
                    } else if !hasOffer {
                        Button("Offer an item to save picks", action: onOffer)
                            .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                    }
                    if hasOffer && !canPick && !picked {
                        Text("You can save up to 50 picks. Remove one in Wants before adding another.")
                            .font(.footnote).foregroundStyle(Color.stone)
                    }
                    if ["published", "reserved"].contains(listing.status) {
                        Button { report = true } label: {
                            Label("Report estimate", systemImage: "flag")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44, alignment: .leading)
                                .foregroundStyle(Color.emerald)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Send this listing’s estimate for review")
                    }
                    if let description = nonempty(listing.publishedDescription ?? listing.description) { Text(description) }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    MarketplaceSafetyMenu(listingID: listing.id, listingTitle: listing.title, traders: [listing.owner], onBlocked: { dismiss() })
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } }
            }
        }
        .sheet(isPresented: $report) { MarketplaceEstimateReport(listing: listing) }
    }
}


/// The revealed object settles onto the sheet like a handover, with no artificial loading delay.
private struct MysteryItemEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false
    let enabled: Bool

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(enabled && !settled && !reduceMotion ? -9 : 0))
            .offset(y: enabled && !settled && !reduceMotion ? 16 : 0)
            .scaleEffect(enabled && !settled && !reduceMotion ? 0.92 : 1)
            .task {
                guard enabled, !settled else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.76)) {
                    settled = true
                }
            }
    }
}

private struct MarketplaceEstimateReport: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let listing: MarketplaceListing
    @State private var reason = ""
    @State private var amount = ""
    @State private var submitting = false
    @State private var submitted = false
    @State private var error: String?

    private var proposedAmount: Double? {
        let input = amount.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard !input.isEmpty else { return nil }
        return Double(input)
    }
    private var amountValid: Bool { amount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (proposedAmount.map { $0.isFinite && $0 > 0 } ?? false) }

    var body: some View {
        NavigationStack {
            MarketPage(title: "Report estimate") {
                if submitted {
                    MarketCard {
                        MarketHeading(title: "Report sent")
                        Text("Your feedback is saved for review.").foregroundStyle(Color.stone)
                        Button("Done") { dismiss() }.buttonStyle(FirstRunButtonStyle())
                    }
                } else {
                    MarketCard {
                        Text(listing.title).font(.headline)
                        MarketplaceEstimateLine(listing: listing)
                        TextField("What seems wrong?", text: $reason, axis: .vertical)
                            .lineLimit(3...6).marketField()
                            .accessibilityIdentifier("estimate-report-reason")
                        if let estimate = listing.estimatedValue {
                            TextField("Suggested value in \(estimate.currency) (optional)", text: $amount)
                                .keyboardType(.decimalPad).marketField()
                                .accessibilityIdentifier("estimate-report-amount")
                        }
                        if !amountValid { Text("Enter a positive amount.").font(.footnote).foregroundStyle(Color.clay) }
                        if let error { Text(error).foregroundStyle(Color.clay) }
                        Button(submitting ? "Sending…" : "Send report") { Task { await send() } }
                            .buttonStyle(FirstRunButtonStyle())
                            .disabled(submitting || nonempty(reason) == nil || reason.count > 1000 || !amountValid)
                    }
                }
            }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() }.disabled(submitting) } }
            .interactiveDismissDisabled(submitting)
        }
    }

    private func send() async {
        guard let text = nonempty(reason), amountValid, !submitting else { return }
        submitting = true
        defer { submitting = false }
        do {
            try await store.client.reportValuation(listingID: listing.id, reason: text, suggestedAmount: proposedAmount)
            submitted = true
        } catch { self.error = error.localizedDescription }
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
