import CoreTransferable
import PhotosUI
import SwiftUI
import SwapCore
import UniformTypeIdentifiers

struct MarketplaceListings: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation
    @State private var editor: EditorTarget?

    struct EditorTarget: Identifiable {
        let listing: MarketplaceListing?
        var id: String { listing?.id ?? "new" }
    }

    var body: some View {
        MarketPage(title: "My item", subtitle: "Add a photo, check the details, and put your item on the line.") {
            Button("Offer an item") { editor = EditorTarget(listing: nil) }
                .buttonStyle(FirstRunButtonStyle(kind: store.myListings.isEmpty ? .primary : .secondary))
            if store.myListings.isEmpty {
                MarketCard {
                    marketSticker("other", tone: .green)
                    MarketHeading(title: "Put an item on the line")
                    Text("A photo is enough to start. We’ll help you fill in the details.").foregroundStyle(Color.stone)
                }
            }
            ForEach(store.myListings) { listing in
                MarketplaceListingCard(listing: listing) { editor = EditorTarget(listing: listing) }
            }
        }
        .refreshable { try? await store.refresh() }
        .sheet(item: $editor) { target in
            MarketplaceListingEditor(listing: target.listing)
                .presentationDragIndicator(.visible)
        }
    }
}

private struct MarketplaceListingCard: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation
    @State private var usePolish = false
    @State private var confirmWithdraw = false
    let listing: MarketplaceListing
    let edit: () -> Void

    var body: some View {
        MarketCard {
            HStack(spacing: 12) {
                MarketplaceThumbnail(path: listing.marketPhoto, category: listing.category, title: listing.title, tone: .green)
                VStack(alignment: .leading, spacing: 4) {
                    MarketHeading(title: listing.title)
                    Text(listing.marketStatus).font(.subheadline.weight(.semibold)).foregroundStyle(Color.stone)
                }
            }
            if let value = listing.valuation?.estimatedValue ?? listing.estimatedValue {
                Text(value.formatted)
                    .font(.rounded(27, .heavy, relativeTo: .title))
                    .accessibilityLabel("Estimated value \(value.formatted)")
                Text("\(value.basisSummary) · \(value.confidence.map { "\($0.capitalized) confidence" } ?? "confidence unavailable")")
                    .font(.subheadline).foregroundStyle(Color.stone)
            }

            if listing.estimateStatus == "pending" {
                Label("Estimate in progress", systemImage: "clock").font(.footnote).foregroundStyle(Color.stone)
            }
            if let valuation = listing.valuation, listing.status != "published" {
                valuationDetails(valuation)
            }
            switch listing.status {
            case "draft", "needs_more_info", "rejected":
                Button("Edit listing", action: edit).buttonStyle(FirstRunButtonStyle(kind: .secondary))
                if listing.status == "draft" && listing.media.contains(where: { $0.kind == "photo" }) {
                    Button("Publish item") {
                        navigation.run { try await store.publishListing(id: listing.id) }
                    }.buttonStyle(FirstRunButtonStyle())
                }
            case "awaiting_owner_approval":
                Button("Approve and publish") {
                    navigation.run {
                        try await store.approveListing(id: listing.id, useSuggestedDescription: usePolish, description: nil)
                    }
                }
                .buttonStyle(FirstRunButtonStyle())
                Button("Decline estimate") {
                    navigation.run { try await store.rejectListing(id: listing.id) }
                }
                .buttonStyle(FirstRunButtonStyle(kind: .secondary))
            case "published":
                Button("Edit wants") {
                    navigation.wantsListingID = listing.id
                    navigation.tab = .wants
                }
                .buttonStyle(FirstRunButtonStyle())
                Button("Withdraw listing") { confirmWithdraw = true }.buttonStyle(FirstRunButtonStyle(kind: .secondary))
            default:
                EmptyView()
            }
        }
        .disabled(navigation.busy)
        .confirmationDialog("Withdraw this listing?", isPresented: $confirmWithdraw, titleVisibility: .visible) {
            Button("Withdraw listing", role: .destructive) {
                navigation.run { try await store.withdrawListing(id: listing.id) }
            }
        } message: {
            Text("Open offers using this item will be canceled.")
        }
    }

    @ViewBuilder
    private func valuationDetails(_ valuation: MarketplaceValuation) -> some View {
        if let reason = valuation.rejectionReason { Text(reason).foregroundStyle(Color.clay) }
        if let questions = valuation.questionsForSeller {
            ForEach(questions.indices, id: \.self) { index in
                Label(questions[index], systemImage: "questionmark.circle").foregroundStyle(Color.stone)
            }
        }
        DisclosureGroup("How we estimated the value") {
            VStack(alignment: .leading, spacing: 10) {
                Text(valuation.reasoning)
                if let reference = valuation.currentNewPrice {
                    ForEach(Array(reference.sources.enumerated()), id: \.offset) { _, source in
                        if let url = URL(string: source.url), url.scheme == "https" || url.scheme == "http" {
                            Link(source.title, destination: url)
                        } else {
                            Text(source.title)
                        }
                    }
                }
                ForEach(Array(valuation.detectedDefects.enumerated()), id: \.offset) { _, defect in
                    Text(defect.description)
                }
                ForEach(Array(valuation.mismatches.enumerated()), id: \.offset) { _, mismatch in
                    Text(mismatch)
                }
            }
            .padding(.top, 6)
            .foregroundStyle(Color.stone)
        }
        if listing.status == "awaiting_owner_approval", let suggestion = valuation.suggestedDescription {
            Toggle("Use the suggested description", isOn: $usePolish).tint(Color.emerald)
            if usePolish { Text(suggestion).foregroundStyle(Color.stone).marketField() }
        }
    }
}

private struct MarketplaceListingEditor: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(SwapIntelligence.self) private var ai
    @State private var draft: ListingDraft?
    @State private var previewPhoto: Data?
    @State private var drafting = false
    @State private var categoryChosen = false
    @State private var input: MarketplaceListingInput
    @State private var listingID: String?
    @State private var brand: String
    @State private var model: String
    @State private var age: String
    @State private var price: String
    @State private var currency: String
    @State private var defects: String
    @State private var photoPicks: [PhotosPickerItem] = []
    @State private var videoPick: PhotosPickerItem?
    @State private var working = false
    @State private var error: String?
    @State private var showMoreDetails: Bool

    init(listing: MarketplaceListing?) {
        _input = State(initialValue: listing?.input ?? MarketplaceListingInput())
        _listingID = State(initialValue: listing?.id)
        _brand = State(initialValue: listing?.brand ?? "")
        _model = State(initialValue: listing?.model ?? "")
        _age = State(initialValue: listing?.usageMonths.map(String.init) ?? "")
        _price = State(initialValue: listing?.purchasePrice.map { String($0.amount) } ?? "")
        _currency = State(initialValue: listing?.purchasePrice?.currency ?? "EUR")
        _defects = State(initialValue: listing?.declaredDefects.map(\.description).joined(separator: "\n") ?? "")
        _showMoreDetails = State(initialValue: listing.map {
            $0.brand != nil || $0.model != nil || $0.usageMonths != nil || $0.purchasePrice != nil || !$0.declaredDefects.isEmpty
        } ?? false)
    }

    private var existingMedia: [MarketplaceMedia] {
        store.myListings.first(where: { $0.id == listingID })?.media ?? []
    }

    var body: some View {
        MarketPage(title: listingID == nil ? "Offer an item" : "Edit your item") {
            MarketCard {
                if let previewPhoto, let image = UIImage(data: previewPhoto) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 190)
                        .clipShape(.rect(cornerRadius: 16))
                        .accessibilityLabel("Your selected item photo")
                }
                PhotosPicker(selection: $photoPicks, maxSelectionCount: 6, matching: .images) {
                    Label(photoPicks.isEmpty ? "Add photos" : "\(photoPicks.count) photos selected", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                Text("Show the item clearly, including any wear or defects. Video is optional.")
                    .font(.footnote).foregroundStyle(Color.stone)
                if drafting {
                    ProgressView("Reading your photo…")
                } else if let draft, draft.recognised, !draft.title.isEmpty {
                    Button("Use: \(draft.title)") {
                        input.title = draft.title
                        if !categoryChosen { input.category = draft.category.rawValue }
                    }
                    .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                    Text(draft.conditionQuestion).font(.footnote).foregroundStyle(Color.stone)
                }
                ForEach(existingMedia) { media in
                    HStack {
                        Label(media.kind == "video" ? "Uploaded video" : "Uploaded photo", systemImage: media.kind == "video" ? "video" : "photo")
                        Spacer(minLength: 8)
                        Button(role: .destructive) {
                            guard let id = listingID else { return }
                            Task { await removeMedia(listingID: id, mediaID: media.id) }
                        } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                        .accessibilityLabel("Remove uploaded \(media.kind == "video" ? "video" : "photo")")
                    }
                }
            }
            MarketCard {
                TextField("Item title", text: $input.title).marketField().accessibilityIdentifier("market-item-title")
                Picker("Category", selection: Binding(
                    get: { input.category }, set: { input.category = $0; categoryChosen = true }
                )) {
                    ForEach(ItemCategory.allCases) { category in Text(category.title).tag(category.rawValue) }
                }
                TextField("Condition and any defects", text: $input.description, axis: .vertical)
                    .lineLimit(2...5).marketField().accessibilityIdentifier("market-item-description")
                Text("Check any suggested details before publishing. The estimate appears when it’s ready.")
                    .font(.footnote).foregroundStyle(Color.stone)
                Text("When verification runs with Anthropic, your listing photos are sent to estimate value.")
                    .font(.footnote).foregroundStyle(Color.stone)
                DisclosureGroup("More details (optional)", isExpanded: $showMoreDetails) {
                    VStack(alignment: .leading, spacing: 14) {
                        TextField("Brand (if known)", text: $brand).marketField()
                        TextField("Model (if known)", text: $model).marketField()
                        TextField("Months used", text: $age).keyboardType(.numberPad).marketField()
                        Text("Original price helps estimate today’s value. It is separate from the estimate other traders see.")
                            .font(.footnote).foregroundStyle(Color.stone)
                        ViewThatFits(in: .horizontal) {
                            HStack { priceFields }
                            VStack { priceFields }
                        }
                        TextField("Known defects, one per line", text: $defects, axis: .vertical)
                            .lineLimit(2...5).marketField()
                        PhotosPicker(selection: $videoPick, matching: .videos, preferredItemEncoding: .current) {
                            Label(videoPick == nil ? "Add optional video" : "Video selected", systemImage: "video")
                        }
                        .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                    }
                    .padding(.top, 12)
                }
                .tint(Color.emerald)
            }
            if let error { Text(error).foregroundStyle(Color.clay).accessibilityAddTraits(.updatesFrequently) }
            Button("Save draft") { Task { await save(submit: false) } }
                .buttonStyle(FirstRunButtonStyle(kind: .secondary)).disabled(working || !canSave)
            Button("Close") { dismiss() }.frame(minHeight: 44).disabled(working)
        }
        .interactiveDismissDisabled(working)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if working { ProgressView("Saving your item…") }
                Button("Publish item") { Task { await save(submit: true) } }
                    .buttonStyle(FirstRunButtonStyle())
                    .disabled(working || drafting || !canSave || !hasSubmissionPhoto)
                if !hasSubmissionPhoto { Text("Add a photo to publish.").font(.footnote).foregroundStyle(Color.stone) }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 8)
            .frame(maxWidth: .infinity).background(Color.bone)
        }
        .task(id: photoPicks) { await draftPhoto() }
    }

    @ViewBuilder private var priceFields: some View {
        TextField("Original price", text: $price).keyboardType(.decimalPad).marketField()
        TextField("Currency", text: $currency)
            .textInputAutocapitalization(.characters).autocorrectionDisabled().marketField()
    }

    private func draftPhoto() async {
        guard let photo = photoPicks.first else { return }
        drafting = true
        defer { drafting = false }
        guard let raw = try? await photo.loadTransferable(type: Data.self),
              let prepared = PhotoProcessing.prepared(raw), !Task.isCancelled else { return }
        previewPhoto = prepared
        let result = await ai.draft(from: prepared)
        guard !Task.isCancelled else { return }
        draft = result
        if result.recognised, !categoryChosen { input.category = result.category.rawValue }
    }

    private var canSave: Bool { (input.title.trimmingCharacters(in: .whitespacesAndNewlines).count) >= 3 }
    private var hasSubmissionPhoto: Bool { existingMedia.contains { $0.kind == "photo" } || !photoPicks.isEmpty }

    private func save(submit: Bool) async {
        guard !working else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            input.brand = nonempty(brand)
            input.model = nonempty(model)
            if let enteredAge = nonempty(age), (Int(enteredAge).map { !(0...1200).contains($0) } ?? true) {
                throw ListingEditorError.invalidAge
            }
            input.usageMonths = nonempty(age).flatMap(Int.init)
            if let enteredPrice = nonempty(price) {
                let decimal = Double(enteredPrice.replacingOccurrences(of: ",", with: "."))
                guard let decimal, decimal.isFinite, decimal > 0, decimal <= 10_000_000,
                      currency.trimmingCharacters(in: .whitespacesAndNewlines).count == 3 else {
                    throw ListingEditorError.invalidPrice
                }
                input.purchasePrice = MarketplaceMoney(amount: decimal, currency: currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
            } else { input.purchasePrice = nil }
            input.declaredDefects = defects.components(separatedBy: .newlines)
                .compactMap(nonempty).map(MarketplaceDefect.init(description:))
            let listing: MarketplaceListing
            if let id = listingID { listing = try await store.updateListing(id: id, input: input) }
            else { listing = try await store.createListing(input) }
            listingID = listing.id

            if let videoPick {
                guard let movie = try await videoPick.loadTransferable(type: MarketplaceMovie.self) else {
                    throw ListingEditorError.unreadableMedia
                }
                defer { try? FileManager.default.removeItem(at: movie.url) }
                let mime = movie.url.pathExtension.lowercased() == "mov" ? "video/quicktime" : "video/mp4"
                try await store.uploadMedia(listingID: listing.id, fileURL: movie.url, mimeType: mime, kind: "video")
                self.videoPick = nil
            }
            while let photo = photoPicks.first {
                guard let raw = try await photo.loadTransferable(type: Data.self),
                      let image = UIImage(data: raw), let data = preparedJPEG(image)
                else { throw ListingEditorError.unreadableMedia }
                try await store.uploadMedia(listingID: listing.id, data: data, filename: "photo.jpg", mimeType: "image/jpeg", kind: "photo")
                photoPicks.removeFirst()
            }
            if submit { try await store.publishListing(id: listing.id) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func removeMedia(listingID: String, mediaID: String) async {
        guard !working else { return }
        working = true
        error = nil
        defer { working = false }
        do { try await store.deleteMedia(listingID: listingID, mediaID: mediaID) }
        catch { self.error = error.localizedDescription }
    }

    private func preparedJPEG(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, 1600 / longest)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.82) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

private struct MarketplaceMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { file in
            let ext = file.file.pathExtension.lowercased()
            guard ["mov", "mp4", "m4v"].contains(ext) else { throw ListingEditorError.unreadableMedia }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try FileManager.default.copyItem(at: file.file, to: url)
            return MarketplaceMovie(url: url)
        }
    }
}

private enum ListingEditorError: LocalizedError {
    case invalidAge, invalidPrice, unreadableMedia

    var errorDescription: String? {
        switch self {
        case .invalidAge: "Enter the number of months as a whole number from 0 to 1200."
        case .invalidPrice: "Enter a valid price and a three-letter currency such as EUR."
        case .unreadableMedia: "This file couldn’t be read. Choose a clear photo or a MOV or MP4 video."
        }
    }
}

extension MarketplaceListing {
    var marketPhoto: String? { media.first { $0.kind == "photo" }?.url ?? media.first { $0.kind == "video_frame" }?.url }

    var marketStatus: String {
        switch status {
        case "draft": "Draft"
        case "submitted", "valuating": "Verification in progress"
        case "awaiting_owner_approval": "Estimate ready for review"
        case "needs_more_info": "More detail needed"
        case "rejected": "Verification declined"
        case "published": "Published"
        case "reserved": "Reserved for handover"
        case "swapped": "Swapped"
        case "withdrawn": "Withdrawn"
        default: status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
