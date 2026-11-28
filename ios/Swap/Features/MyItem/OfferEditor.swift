import SwiftUI
import PhotosUI
import SwapCore

/// Photo → AI draft → edit → review & confirm → publish. Also edits an uncommitted item.
struct OfferEditor: View {
    let route: EditorRoute
    @Environment(SwapStore.self) private var store
    @Environment(SwapIntelligence.self) private var ai
    @Environment(\.dismiss) private var dismiss

    @FocusState private var titleFocused: Bool
    @State private var form = OfferForm()
    @State private var drafting = false
    @State private var draft: ListingDraft?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showReview = false
    @State private var started = false
    @State private var draftTask: Task<Void, Never>?

    private var isEdit: Bool { if case .edit = route { true } else { false } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    photoHeader
                    if let draft { DraftBanner(draft: draft) }
                    fields
                }
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.l)
            }
            .scrollDismissesKeyboard(.interactively)
            .glowBackground(0.7)
            .navigationTitle(isEdit ? "Edit item" : "Offer an item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
            }
            .safeAreaBar(edge: .bottom) {
                Button { showReview = true } label: { ActionLabel(title: "Review", symbol: "checkmark.circle") }
                    .primaryAction()
                    .disabled(!form.isComplete || drafting)
                    .padding(.horizontal, Space.page)
                    .padding(.bottom, Space.xs)
                    .actionBarBacking()
            }
            .navigationDestination(isPresented: $showReview) {
                OfferReview(form: form, isEdit: isEdit, editingID: editingID) { dismiss() }
            }
        }
        .interactiveDismissDisabled(drafting)
        .task {
            guard !started else { return }
            started = true
            await start()
        }
        .onChange(of: pickerItem) { _, new in
            guard let new else { return }
            Task {
                if let data = try? await new.loadTransferable(type: Data.self), let prepared = PhotoProcessing.prepared(data) {
                    form.photo = prepared
                    pickerItem = nil
                    if !isEdit {
                        draftTask?.cancel()
                        draftTask = Task { await runDraft(prepared) }
                    }
                }
            }
        }
        .onAppear { ai.prewarm() }
    }

    private var editingID: UUID? { if case .edit(let item) = route { item.id } else { nil } }

    private func start() async {
        switch route {
        case .edit(let item):
            form = OfferForm(item: item)
        case .new(let photo):
            form.handoverArea = store.community
            form.photo = photo
            if let photo { await runDraft(photo) }
        }
    }

    private func runDraft(_ data: Data) async {
        withMotion(Motion.smooth) { drafting = true }
        let result = await ai.draft(from: data)
        guard !Task.isCancelled else { return }
        withMotion(Motion.smooth) {
            // A new photo replaces what the previous draft filled, never what the user typed.
            if form.suggested.contains(.title) { form.title = "" }
            if form.suggested.contains(.details) { form.details = "" }
            if form.suggested.contains(.category) { form.category = .other }
            form.suggested = []
            draft = result
            // Only fill what the user hasn't written themselves.
            if result.recognised {
                if form.title.trimmingCharacters(in: .whitespaces).isEmpty, !result.title.isEmpty {
                    form.title = result.title
                    form.suggested.insert(.title)
                }
                if form.category == .other, !form.categoryChosen {
                    form.category = result.category
                    form.suggested.insert(.category)
                }
                if form.details.trimmingCharacters(in: .whitespaces).isEmpty, !result.details.isEmpty {
                    form.details = result.details
                    form.suggested.insert(.details)
                }
            }
            drafting = false
        }
        Haptics.tap(.light)
    }

    // MARK: Photo

    private var photoHeader: some View {
        let photoTitle = form.photo == nil ? "Add photo" : "Change"
        return ZStack {
            if let data = form.photo, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                SymbolArt(symbol: form.category.symbol)
            }
        }
        .frame(height: 220)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay {
            if drafting { ScanningOverlay() }
        }
        .overlay(alignment: .bottomTrailing) {
            if !drafting {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(photoTitle, systemImage: "photo")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.chunkySecondary)
                .padding(Space.s)
            }
        }
        .padding(.top, Space.xs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(drafting ? "Reading your photo" : "Item photo")
    }

    // MARK: Fields

    private var fields: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Field(label: "Title", suggested: form.suggested.contains(.title)) {
                TextField("Add a title", text: $form.title)
                    .font(.body.weight(.medium))
                    .focused($titleFocused)
                    .submitLabel(.done)
                    .onSubmit { titleFocused = false }
                    .onChange(of: form.title) { _, new in if new != draft?.title { form.touched(.title) } }
            }

            Field(label: "Category", suggested: form.suggested.contains(.category), plain: true) {
                ScrollView(.horizontal) {
                    GlassEffectContainer(spacing: Space.xs) {
                        HStack(spacing: Space.xs) {
                            ForEach(ItemCategory.allCases) { c in
                                Chip(title: c.title, symbol: c.symbol, isSelected: form.category == c) {
                                    withMotion(Motion.snappy) { form.category = c }
                                    form.categoryChosen = true
                                    form.touched(.category)
                                }
                                .accessibilityIdentifier("offer-category-\(c.rawValue)")
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .scrollIndicators(.hidden)
            }

            Field(label: "Description", suggested: form.suggested.contains(.details)) {
                TextField("A sentence about what it is", text: $form.details, axis: .vertical)
                    .lineLimit(2...5)
                    .onChange(of: form.details) { _, new in if new != draft?.details { form.touched(.details) } }
            }

            Field(label: "Condition", plain: true) {
                VStack(alignment: .leading, spacing: Space.s) {
                    Picker("Condition", selection: $form.condition) {
                        ForEach(ItemCondition.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if let q = draft?.conditionQuestion, !q.isEmpty {
                        Text(q).font(.footnote).foregroundStyle(Color.stone)
                    }
                }
            }

            Field(label: "Known defects") {
                TextField("Scratches, missing parts… or “None”", text: $form.defects, axis: .vertical)
                    .lineLimit(1...4)
            }

            Field(label: "Handover area") {
                VStack(alignment: .leading, spacing: Space.s) {
                    TextField("Where you can meet", text: $form.handoverArea)
                    ScrollView(.horizontal) {
                        HStack(spacing: Space.xs) {
                            ForEach(Communities.all, id: \.self) { area in
                                Button(area) { form.handoverArea = area }
                                    .font(.caption.weight(.semibold))
                                    .buttonStyle(.bordered)
                                    .tint(.emerald)
                                    .controlSize(.small)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
        }
        .disabled(drafting)
        .opacity(drafting ? 0.45 : 1)
    }
}

struct OfferForm: Equatable {
    enum Key: Hashable { case title, category, details }
    var title = ""
    var details = ""
    var category: ItemCategory = .other
    var condition: ItemCondition = .good
    var defects = ""
    var handoverArea = ""
    var photo: Data?
    var suggested: Set<Key> = []
    /// True once the user picks a category themselves.
    var categoryChosen = false

    init() {}
    init(item: Item) {
        title = item.title
        details = item.details
        category = item.category
        condition = item.condition
        defects = item.defects
        handoverArea = item.handoverArea
        photo = item.photo
    }

    var isComplete: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && !handoverArea.trimmingCharacters(in: .whitespaces).isEmpty
    }

    mutating func touched(_ key: Key) { suggested.remove(key) }
}

/// Label + input well. `plain` skips the well for chips and segmented controls.
private struct Field<Content: View>: View {
    let label: String
    var suggested: Bool = false
    @ViewBuilder var content: Content
    var plain: Bool = false

    init(label: String, suggested: Bool = false, plain: Bool = false, @ViewBuilder content: () -> Content) {
        self.label = label
        self.suggested = suggested
        self.content = content()
        self.plain = plain
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: 6) {
                Eyebrow(text: label)
                if suggested {
                    Tag(text: "Suggested", symbol: "sparkles", tint: .emerald)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .motion(Motion.snappy, value: suggested)
            if plain {
                content
            } else {
                content
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(minHeight: 48)
                    .background(Color.paper.opacity(0.85), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.hairline))
            }
        }
    }
}

/// What the AI saw and how much to trust it.
private struct DraftBanner: View {
    let draft: ListingDraft

    var body: some View {
        GlassCard(padding: Space.m, tint: Color.brandMint.opacity(0.2)) {
            HStack(alignment: .top, spacing: Space.s) {
                Image(systemName: draft.recognised ? "sparkles" : "eye.slash")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.emerald)
                VStack(alignment: .leading, spacing: 4) {
                    Text(draft.recognised ? "Suggested from your photo — check and edit" : "Couldn't recognise this photo")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.ink)
                    Text(draft.recognised
                         ? "Condition and defects are yours to state."
                         : "Fill in the details yourself. Nothing was guessed.")
                        .font(.footnote)
                        .foregroundStyle(Color.stone)
                    if draft.recognised {
                        Text("Saw: \(draft.labels.prefix(3).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(Color.stone)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// Sweeping light over the photo while the draft runs.
private struct ScanningOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.25)
                if !reduceMotion {
                    LinearGradient(colors: [.clear, Color.brandMint.opacity(0.55), .clear],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 90)
                        .offset(y: sweep ? geo.size.height / 2 + 45 : -geo.size.height / 2 - 45)
                        .blendMode(.plusLighter)
                }
                Label("Looking at your photo…", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.onAccentInk, in: .capsule)
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) { sweep = true }
        }
        .transition(.opacity)
    }
}

/// Final check before anything goes live.
private struct OfferReview: View {
    let form: OfferForm
    let isEdit: Bool
    let editingID: UUID?
    let onDone: () -> Void
    @Environment(SwapStore.self) private var store
    @State private var confirmed = false
    @State private var error: String?
    @State private var published = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                let preview = previewItem
                ItemArt(item: preview, radius: Radius.card)
                    .aspectRatio(1.3, contentMode: .fit)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Eyebrow(text: form.category.title, tint: .emerald)
                    Text(form.title)
                        .font(.serif(.title))
                        .foregroundStyle(Color.ink)
                    if !form.details.isEmpty {
                        Text(form.details).font(.body).foregroundStyle(Color.stone)
                    }
                }
                GlassCard(padding: Space.m) {
                    VStack(spacing: 0) {
                        FactRow(label: "Condition", value: form.condition.title, symbol: "sparkle")
                        Divider().overlay(Color.hairline)
                        FactRow(label: "Known defects", value: form.defects.isEmpty ? "None stated" : form.defects, symbol: "exclamationmark.magnifyingglass")
                        Divider().overlay(Color.hairline)
                        FactRow(label: "Handover area", value: form.handoverArea, symbol: "mappin.and.ellipse")
                    }
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.clay)
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.bottom, Space.l)
        }
        .glowBackground(0.7)
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: Space.s) {
                    Button {
                        withMotion(Motion.snappy) { confirmed.toggle() }
                    } label: {
                        HStack(alignment: .top, spacing: Space.s) {
                            Image(systemName: confirmed ? "checkmark.square.fill" : "square")
                                .font(.title3)
                                .foregroundStyle(confirmed ? Color.emerald : Color.stone)
                                .contentTransition(.symbolEffect(.replace))
                            Text("These facts are accurate, and the item is mine to give away.")
                                .font(.subheadline)
                                .foregroundStyle(Color.ink)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(Space.m)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .glassCard(radius: 18)
                    .sensoryFeedback(.selection, trigger: confirmed)
                    .accessibilityAddTraits(confirmed ? .isSelected : [])
                Button(action: publish) {
                    ActionLabel(title: isEdit ? "Save changes" : "Publish", symbol: "arrow.up.circle")
                }
                .primaryAction()
                .disabled(!confirmed)
            }
            .padding(.horizontal, Space.page)
            .padding(.bottom, Space.xs)
            .actionBarBacking()
        }
        .sensoryFeedback(.success, trigger: published)
    }

    private var previewItem: Item {
        Item(id: editingID ?? UUID(), ownerID: store.me?.id ?? UUID(), title: form.title, details: form.details,
             category: form.category, condition: form.condition, defects: form.defects,
             handoverArea: form.handoverArea, photo: form.photo, symbol: form.category.symbol)
    }

    private func publish() {
        var item = previewItem
        item.title = form.title.trimmingCharacters(in: .whitespacesAndNewlines)
        item.defects = form.defects.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if isEdit, let existing = store.myItem {
                var updated = existing
                updated.title = item.title
                updated.details = item.details
                updated.category = item.category
                updated.condition = item.condition
                updated.defects = item.defects
                updated.handoverArea = item.handoverArea
                updated.photo = item.photo
                updated.symbol = item.category == existing.category ? existing.symbol : item.category.symbol
                try store.update(updated)
            } else {
                try store.publish(item)
            }
            published += 1
            onDone()
        } catch {
            withMotion(Motion.smooth) { self.error = error.localizedDescription }
        }
    }
}
