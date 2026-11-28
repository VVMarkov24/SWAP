import SwiftUI
import SwapCore

/// The item photo or a flat illustrated tile.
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
            .overlay(shape.strokeBorder(Color.ink, lineWidth: 1.5))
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
                Color.boneDeep
                Image(systemName: symbol)
                    .font(.system(size: side * 0.34, weight: .bold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(Color.ink)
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
