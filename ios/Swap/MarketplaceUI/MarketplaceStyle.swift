import SwiftUI
import SwapCore

struct MarketPage<Content: View>: View {
    let title: String?
    var subtitle: String? = nil
    var topPadding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if let title {
                    Text(title)
                        .font(.rounded(38, .heavy, relativeTo: .largeTitle))
                        .accessibilityAddTraits(.isHeader)
                }
                if let subtitle {
                    Text(subtitle).font(.body).foregroundStyle(Color.stone)
                }
                content
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20)
            .padding(.top, topPadding)
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.bone
                .frame(height: 1)
                .background(Color.bone.ignoresSafeArea(edges: .top))
                .accessibilityHidden(true)
        }
        .scrollClipDisabled(false)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.bone.ignoresSafeArea())
        .foregroundStyle(Color.ink)
    }
}

struct MarketCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .matteCard()
    }
}

struct MarketHeading: View {
    var title: String

    var body: some View {
        Text(title)
            .font(.rounded(22, .heavy, relativeTo: .title2))
            .accessibilityAddTraits(.isHeader)
    }
}

struct MarketWordmark: View {
    var body: some View {
        BrandLockup(size: 30)
    }
}

struct MarketIconButton: View {
    let label: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .bold))
        }
        .buttonStyle(ChunkyButtonStyle(kind: .secondary, height: 44))
        .frame(width: 50)
        .accessibilityLabel(label)
    }
}

struct MarketField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(12)
            .background(Color.bone, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.ink.opacity(0.19), lineWidth: 1))
    }
}

extension View {
    func marketField() -> some View { modifier(MarketField()) }
}

func marketSticker(_ category: String, title: String? = nil, tone: Sticker.Tone = .bone, size: CGFloat = 48) -> Sticker {
    let titleKey = title?.lowercased() ?? ""
    let symbol: String
    if titleKey.contains("headphone") || titleKey.contains("earbud") {
        symbol = "headphones"
    } else if titleKey.contains("lamp") {
        symbol = "lamp.desk.fill"
    } else {
        symbol = (ItemCategory(rawValue: category) ?? .other).symbol
    }
    return Sticker(item: nil, symbol: symbol, tone: tone, size: size)
}

func nonempty(_ value: String) -> String? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
}

struct MarketplaceThumbnail: View {
    @Environment(MarketplaceStore.self) private var store
    @State private var image: UIImage?
    let path: String?
    let category: String
    var title: String? = nil
    var tone: Sticker.Tone = .bone
    var size: CGFloat = 48

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(.rect(cornerRadius: size * 0.28))
                    .overlay(RoundedRectangle(cornerRadius: size * 0.28).strokeBorder(Color.ink, lineWidth: 1.5))
                    .accessibilityHidden(true)
            } else {
                marketSticker(category, title: title, tone: tone, size: size)
            }
        }
        .task(id: path) {
            image = nil
            guard let path, let data = try? await store.client.mediaData(path: path), !Task.isCancelled else { return }
            image = UIImage(data: data)
        }
    }
}

/// Quiet paper surfaces leave the main action and actual items as the strongest elements.
struct MarketPaper<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 16) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(Color.card, in: .rect(cornerRadius: 24))
    }
}

/// A listing joins the line once when it enters the result set.
private struct MarketArrival: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false
    var order: Int
    func body(content: Content) -> some View {
        content
            .opacity(arrived ? 1 : 0)
            .offset(x: arrived || reduceMotion ? 0 : 14)
            .task {
                guard !arrived else { return }
                if !reduceMotion {
                    do { try await Task.sleep(for: .milliseconds(min(order, 4) * 45)) }
                    catch { return }
                }
                withAnimation(reduceMotion ? Motion.reduced : .spring(response: 0.34, dampingFraction: 0.88)) {
                    arrived = true
                }
            }
    }
}

extension View {
    func marketArrival(order: Int = 0) -> some View { modifier(MarketArrival(order: order)) }
}
