import SwiftUI
import SwapCore

/// Natural-language wants → AI suggestions to confirm → ranked picks → deal-breakers.
struct WantsView: View {
    @Environment(SwapStore.self) private var store
    @Environment(SwapIntelligence.self) private var ai
    @Environment(Router.self) private var router
    @State private var request = ""
    @State private var suggestions: [Suggestion] = []
    @State private var thinking = false
    @State private var searched = false
    @State private var newDealBreaker = ""
    @State private var editMode: EditMode = .inactive
    @FocusState private var requestFocused: Bool

    private var picks: [Item] { store.myWants.acceptable.compactMap(store.item) }

    var body: some View {
        NavigationStack {
            List {
                describeSection
                if searched || thinking { suggestionsSection }
                picksSection
                dealBreakersSection
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .glowBackground()
            .navigationTitle("Wants")
            .environment(\.editMode, $editMode)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { ProfileButton() }
                if picks.count > 1 {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(editMode.isEditing ? "Done" : "Reorder") {
                            withMotion(Motion.snappy) { editMode = editMode.isEditing ? .inactive : .active }
                        }
                    }
                }
            }
            .onAppear {
                if request.isEmpty { request = store.myWants.request }
                ai.prewarm()
            }
        }
    }

    // MARK: Describe

    private var describeSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Space.s) {
                TextField("Anything for my desk setup, preferably compact", text: $request, axis: .vertical)
                    .lineLimit(2...4)
                    .focused($requestFocused)
                    .submitLabel(.search)
                    .onSubmit { Task { await suggest() } }
                    .accessibilityLabel("Describe what you'd like")
                    .accessibilityIdentifier("wantsRequest")
                ViewThatFits(in: .horizontal) {
                    HStack {
                    Label(ai.statusLabel, systemImage: ai.isOnDeviceModelAvailable ? "sparkles" : "text.magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.emerald)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.boneDeep, in: .capsule)
                    Spacer()
                    Button {
                        Task { await suggest() }
                    } label: {
                        if thinking {
                            ProgressView().controlSize(.small).padding(.horizontal, 12)
                        } else {
                            Text("Suggest").font(.subheadline.weight(.semibold)).padding(.horizontal, 4)
                        }
                    }
                    .buttonStyle(.chunky)
                    .tint(.actionFill)
                    .disabled(request.trimmingCharacters(in: .whitespaces).isEmpty || thinking)
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                    Label(ai.statusLabel, systemImage: ai.isOnDeviceModelAvailable ? "sparkles" : "text.magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.emerald)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.boneDeep, in: .capsule)
                    Button {
                        Task { await suggest() }
                    } label: {
                        if thinking {
                            ProgressView().controlSize(.small).padding(.horizontal, 12)
                        } else {
                            Text("Suggest").font(.subheadline.weight(.semibold)).padding(.horizontal, 4)
                        }
                    }
                    .buttonStyle(.chunky)
                    .tint(.actionFill)
                    .disabled(request.trimmingCharacters(in: .whitespaces).isEmpty || thinking)
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Describe it")
        } footer: {
            Text("Suggestions come only from items listed right now. Nothing counts until you add it.")
        }
        .listRowBackground(Color.paper.opacity(0.8))
    }

    // MARK: Suggestions

    private var suggestionsSection: some View {
        Section {
            if thinking {
                HStack(spacing: Space.s) {
                    ProgressView()
                    Text("Reading the listings…").foregroundStyle(Color.stone)
                }
                .padding(.vertical, 6)
            } else if suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nothing listed fits that yet")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.ink)
                    Text("Try broader words, or browse Discover. swap won't invent items that aren't there.")
                        .font(.footnote)
                        .foregroundStyle(Color.stone)
                }
                .padding(.vertical, 4)
            } else {
                ForEach(suggestions) { s in
                    if let item = store.item(s.itemID) {
                        VStack(alignment: .leading, spacing: Space.s) {
                            ItemRow(item: item, caption: s.reason, thumb: 56)
                            HStack {
                                if store.participant(item.ownerID)?.isTestParticipant == true {
                                    Text("Test participant")
                                        .font(.caption)
                                        .foregroundStyle(Color.stone)
                                }
                                Spacer()
                                Button {
                                    confirm(s)
                                } label: {
                                    Label("Add to picks", systemImage: "plus")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .buttonStyle(.chunky)
                                .tint(.actionFill)
                                .accessibilityLabel("Add \(item.title) to your picks")
                            }
                        }
                        .padding(.vertical, 4)
                        .swipeActions {
                            Button("Dismiss") { dismiss(s) }.tint(.stone)
                        }
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }
            }
        } header: {
            HStack {
                Text("Suggestions")
                Spacer()
                if let s = suggestions.first, s.source != .onDevice {
                    Text("Keyword match").textCase(nil)
                }
            }
        } footer: {
            if !suggestions.isEmpty {
                Text("Only add things you'd genuinely accept instead of your own item.")
            }
        }
        .listRowBackground(Color.brandMint.opacity(0.14))
    }

    // MARK: Picks

    private var picksSection: some View {
        Section {
            if picks.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No picks yet")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.ink)
                    Text("Describe what you'd like above, or tap “I'd take this” on items in Discover.")
                        .font(.footnote)
                        .foregroundStyle(Color.stone)
                    Button("Browse Discover") { router.tab = .discover }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.emerald)
                        .padding(.top, 2)
                }
                .padding(.vertical, 6)
            } else {
                ForEach(Array(picks.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: Space.s) {
                        Text("\(index + 1)")
                            .font(.serif(.title3))
                            .foregroundStyle(Color.emerald)
                            .frame(width: 24)
                            .contentTransition(.numericText())
                        ItemRow(item: item,
                                caption: item.availability == .available ? "\(item.condition.title) · \(item.category.title)" : "No longer available",
                                thumb: 48)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Rank \(index + 1): \(item.title)")
                }
                .onMove { from, to in
                    var ids = store.myWants.acceptable
                    ids.move(fromOffsets: from, toOffset: to)
                    withMotion(Motion.snappy) { store.reorderAcceptable(ids) }
                    Haptics.selection()
                }
                .onDelete { offsets in
                    for i in offsets { store.setAcceptable(picks[i].id, false) }
                }
            }
        } header: {
            HStack {
                Text("Your picks")
                Spacer()
                Text("\(picks.count)").monospacedDigit()
            }
        } footer: {
            if picks.count > 1 {
                Text("Drag to rank; swap prefers your higher picks when several loops are possible. More picks means more possible loops, not a guarantee.")
            }
        }
        .listRowBackground(Color.paper.opacity(0.8))
    }

    // MARK: Deal-breakers

    private var dealBreakersSection: some View {
        Section {
            if !store.myWants.dealBreakers.isEmpty {
                FlowChips(items: store.myWants.dealBreakers) { text in
                    var list = store.myWants.dealBreakers
                    list.removeAll { $0 == text }
                    withMotion(Motion.snappy) { store.setDealBreakers(list) }
                }
                .padding(.vertical, 4)
            }
            HStack {
                TextField("e.g. no clothing, nothing over 2 kg", text: $newDealBreaker)
                    .submitLabel(.done)
                    .onSubmit(addDealBreaker)
                Button("Add", action: addDealBreaker)
                    .font(.subheadline.weight(.semibold))
                    .disabled(newDealBreaker.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Deal-breakers")
        } footer: {
            Text("Suggestions that hit a deal-breaker are never shown.")
        }
        .listRowBackground(Color.paper.opacity(0.8))
    }

    private func addDealBreaker() {
        let text = newDealBreaker.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !store.myWants.dealBreakers.contains(text) else { return }
        withMotion(Motion.snappy) { store.setDealBreakers(store.myWants.dealBreakers + [text]) }
        newDealBreaker = ""
        Haptics.selection()
    }

    private func suggest() async {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !thinking else { return }
        requestFocused = false
        store.setRequest(text)
        withMotion(Motion.smooth) { thinking = true; searched = true }
        let picked = Set(store.myWants.acceptable)
        let candidates = store.availableItems.filter { !picked.contains($0.id) }
        let result = await ai.suggestions(for: text, in: candidates, dealBreakers: store.myWants.dealBreakers, limit: 5)
        let currentPicks = Set(store.myWants.acceptable)
        let currentMatches = result.compactMap { store.item($0.itemID) }.filter { !currentPicks.contains($0.id) }
        let eligibleIDs = Set(WantsMatcher.eligible(currentMatches, dealBreakers: store.myWants.dealBreakers).map(\.id))
        withMotion(Motion.smooth) {
            suggestions = result.filter { eligibleIDs.contains($0.itemID) }
            thinking = false
        }
    }

    private func confirm(_ s: Suggestion) {
        withMotion(Motion.smooth) {
            store.setAcceptable(s.itemID, true)
            suggestions.removeAll { $0.id == s.id }
        }
        Haptics.selection()
    }

    private func dismiss(_ s: Suggestion) {
        withMotion(Motion.smooth) { suggestions.removeAll { $0.id == s.id } }
    }
}

/// Wrapping removable chips.
private struct FlowChips: View {
    let items: [String]
    let remove: (String) -> Void

    var body: some View {
        FlowLayout(spacing: Space.xs) {
            ForEach(items, id: \.self) { text in
                Button { remove(text) } label: {
                    HStack(spacing: 6) {
                        Text(text).font(.subheadline.weight(.medium))
                        Image(systemName: "xmark").font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 34)
                    .background(Color.clay.opacity(0.10), in: .capsule)
                    .overlay(Capsule().strokeBorder(Color.clay.opacity(0.25)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Deal-breaker: \(text)")
                .accessibilityHint("Removes it")
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
