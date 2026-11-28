import SwiftUI
import PhotosUI
import SwapCore

enum EditorRoute: Identifiable {
    case new(photo: Data?)
    case edit(Item)
    var id: String {
        switch self {
        case .new(let photo): "new-\(photo?.count ?? 0)"
        case .edit(let item): "edit-\(item.id)"
        }
    }
}

struct MyItemView: View {
    @Environment(SwapStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(SwapIntelligence.self) private var ai
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var editor: EditorRoute?
    @State private var confirmWithdraw = false
    @State private var errorMessage: String?
    @State private var loadingPhoto = false

    private var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if let item = store.myItem {
                        offered(item)
                    } else {
                        empty
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.xxl)
            }
            .navigationTitle("My item")
            .onAppear { ai.prewarm() }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ProfileButton() } }
            .glowBackground()
            .sheet(item: $editor) { route in
                OfferEditor(route: route)
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { data in
                    showCamera = false
                    if let data { editor = .new(photo: PhotoProcessing.prepared(data)) }
                }
                .ignoresSafeArea()
            }
            .onChange(of: pickerItem) { _, new in
                guard let new else { return }
                loadingPhoto = true
                Task {
                    let data = try? await new.loadTransferable(type: Data.self)
                    loadingPhoto = false
                    pickerItem = nil
                    if let data, let prepared = PhotoProcessing.prepared(data) {
                        editor = .new(photo: prepared)
                    } else {
                        errorMessage = "That photo couldn't be loaded. Try another one, or enter the details manually."
                    }
                }
            }
            .alert("Something went wrong", isPresented: .constant(errorMessage != nil), presenting: errorMessage) { _ in
                Button("OK") { errorMessage = nil }
            } message: { Text($0) }
            .confirmationDialog("Withdraw your item?", isPresented: $confirmWithdraw, titleVisibility: .visible) {
                Button("Withdraw", role: .destructive) { withdraw() }
                Button("Keep it listed", role: .cancel) {}
            } message: {
                Text("It disappears from Discover and any proposed swap that includes it is canceled.")
            }
        }
    }

    // MARK: Empty

    private var empty: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            ZStack {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(Color.emerald.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
                VStack(spacing: Space.s) {
                    if loadingPhoto {
                        ProgressView().controlSize(.large)
                    } else {
                        Image(systemName: "camera.macro")
                            .font(.system(size: 44, weight: .light))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.emerald)
                    }
                    Text("One item at a time")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.stone)
                }
            }
            .aspectRatio(1.3, contentMode: .fit)
            .padding(.top, Space.s)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Space.xs) {
                Text("What will you offer?")
                    .font(.serif(.largeTitle))
                    .foregroundStyle(Color.ink)
                Text("A photo is enough to start. swap suggests a title and description; you check every fact before it goes live.")
                    .font(.body)
                    .foregroundStyle(Color.stone)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: Space.s) {
                PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                    ActionLabel(title: "Choose a photo", symbol: "photo.on.rectangle")
                }
                .primaryAction()
                if cameraAvailable {
                    Button { showCamera = true } label: { ActionLabel(title: "Take a photo", symbol: "camera") }
                        .secondaryAction()
                }
                Button { editor = .new(photo: nil) } label: {
                    Text("Enter details without a photo")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.emerald)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    // MARK: Offered

    private func offered(_ item: Item) -> some View {
        let proposal = store.myActiveProposal
        let locked = proposal.map { $0.status != .awaiting } ?? false
        return VStack(alignment: .leading, spacing: Space.l) {
            ItemArt(item: item, radius: Radius.card)
                .aspectRatio(1.15, contentMode: .fit)
                .shadow(color: Color.evergreen.opacity(0.10), radius: 20, y: 10)
                .padding(.top, Space.xs)

            VStack(alignment: .leading, spacing: Space.xs) {
                Eyebrow(text: item.category.title, tint: .emerald)
                Text(item.title)
                    .font(.serif(.title))
                    .foregroundStyle(Color.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if !item.details.isEmpty {
                    Text(item.details)
                        .font(.body)
                        .foregroundStyle(Color.stone)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Availability and trade status are separate facts.
            GlassCard(padding: Space.m) {
                VStack(spacing: 0) {
                    HStack {
                        Text("Listing").font(.subheadline).foregroundStyle(Color.stone)
                        Spacer()
                        StatusPill(text: item.availability.title, tint: item.availability.tint)
                    }
                    .padding(.vertical, 8)
                    Divider().overlay(Color.hairline)
                    HStack {
                        Text("Swap").font(.subheadline).foregroundStyle(Color.stone)
                        Spacer()
                        Button { router.tab = .swaps } label: {
                            StatusPill(text: tradeStatus(proposal),
                                       tint: proposal?.status.tint ?? .stone,
                                       pulsing: proposal?.status == .awaiting)
                        }
                        .buttonStyle(.plain)
                        .disabled(proposal == nil)
                    }
                    .padding(.vertical, 8)
                }
            }

            GlassCard(padding: Space.m) {
                VStack(spacing: 0) {
                    FactRow(label: "Condition", value: item.condition.title, symbol: "sparkle")
                    Divider().overlay(Color.hairline)
                    FactRow(label: "Known defects", value: item.defects.isEmpty ? "None stated" : item.defects, symbol: "exclamationmark.magnifyingglass")
                    Divider().overlay(Color.hairline)
                    FactRow(label: "Handover area", value: item.handoverArea.isEmpty ? "Not set" : item.handoverArea, symbol: "mappin.and.ellipse")
                }
            }

            VStack(spacing: Space.s) {
                Button { editor = .edit(item) } label: { ActionLabel(title: "Edit details", symbol: "pencil") }
                    .secondaryAction()
                    .disabled(proposal != nil)
                Button { confirmWithdraw = true } label: { ActionLabel(title: "Withdraw item") }
                    .destructiveAction()
                    .disabled(locked)
                if locked {
                    Text("Your item is reserved for a confirmed swap, so it can't be edited or withdrawn. Use Report a problem on the Swaps tab if something changed.")
                        .font(.footnote)
                        .foregroundStyle(Color.stone)
                        .fixedSize(horizontal: false, vertical: true)
                } else if proposal != nil {
                    Text("Your item is in a proposed swap, so its details are frozen. Withdrawing cancels that proposal.")
                        .font(.footnote)
                        .foregroundStyle(Color.stone)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func tradeStatus(_ p: Proposal?) -> String {
        guard let p else { return "Not in a swap yet" }
        switch p.status {
        case .awaiting: return "Proposed swap"
        case .confirmed, .handover: return "Confirmed swap"
        default: return p.status.title
        }
    }

    private func withdraw() {
        do {
            try withMotion(Motion.smooth) { try store.withdrawMyItem() }
            Haptics.warning()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Downscales photos so the on-device store stays light.
enum PhotoProcessing {
    static func prepared(_ data: Data, maxSide: CGFloat = 1200) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return rendered.jpegData(compressionQuality: 0.8)
    }
}

/// System camera.
struct CameraPicker: UIViewControllerRepresentable {
    let onFinish: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (Data?) -> Void
        init(onFinish: @escaping (Data?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let image = info[.originalImage] as? UIImage
            onFinish(image?.jpegData(compressionQuality: 0.9))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}
