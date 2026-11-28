import SwiftUI
import SwapCore

/// The item's photo, or its SF Symbol set on a quiet mint tile.
struct ItemArt: View {
    let item: Item
    var radius: CGFloat = Radius.tile

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Color.clear
            .overlay {
                if let data = item.photo, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    SymbolArt(symbol: item.symbol)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.55), lineWidth: 1).blendMode(.overlay))
            .overlay(shape.strokeBorder(Color.hairline.opacity(0.6), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

struct SymbolArt: View {
    let symbol: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                Color.paper
                RadialGradient(colors: [Color.brandMint.opacity(scheme == .dark ? 0.16 : 0.55), .clear],
                               center: .init(x: 0.3, y: 0.2), startRadius: 0, endRadius: side * 1.1)
                Image(systemName: symbol)
                    .font(.system(size: side * 0.34, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.emerald)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// Compact row: thumbnail, title, one line of facts.
struct ItemRow: View {
    let item: Item
    var caption: String? = nil
    var thumb: CGFloat = 56

    var body: some View {
        HStack(spacing: Space.s) {
            ItemArt(item: item, radius: Radius.small)
                .frame(width: thumb, height: thumb)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(2)
                Text(caption ?? "\(item.condition.title) · \(item.category.title)")
                    .font(.footnote)
                    .foregroundStyle(Color.stone)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
