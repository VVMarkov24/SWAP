import SwiftUI
import SwapCore

// Loop Line building blocks: chunky press buttons, flat stickers and matte cards.

// MARK: - Chunky press button

/// Solid face on a darker bottom edge. Pressing pushes the face down onto the edge, with a haptic.
struct ChunkyButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    var kind: Kind = .primary
    var height: CGFloat = 56

    static let edge: CGFloat = 5

    func makeBody(configuration: Configuration) -> some View {
        ChunkyBody(configuration: configuration, kind: kind, height: height)
    }

    private struct ChunkyBody: View {
        let configuration: Configuration
        let kind: Kind
        let height: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let pressed = configuration.isPressed && isEnabled
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            ZStack(alignment: .top) {
                shape.fill(edgeColor)
                    .frame(height: height)
                    .offset(y: ChunkyButtonStyle.edge)
                configuration.label
                    .font(.rounded(17, .heavy, relativeTo: .headline))
                    .foregroundStyle(kind == .primary ? Color.onAccentInk : Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, Space.m)
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .background(faceColor, in: shape)
                    .overlay {
                        if kind == .secondary { shape.strokeBorder(Color.ink, lineWidth: 2) }
                    }
                    .offset(y: pressed ? ChunkyButtonStyle.edge : 0)
            }
            .frame(height: height + ChunkyButtonStyle.edge, alignment: .top)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : .spring(response: 0.16, dampingFraction: 0.62), value: pressed)
            .sensoryFeedback(.impact(weight: .medium, intensity: 0.8), trigger: pressed) { _, now in now }
        }

        private var faceColor: Color { kind == .primary ? .swapGreen : .card }
        private var edgeColor: Color { kind == .primary ? .swapGreenEdge : .ink }
    }
}

extension ButtonStyle where Self == ChunkyButtonStyle {
    static var chunky: ChunkyButtonStyle { ChunkyButtonStyle() }
    static var chunkySecondary: ChunkyButtonStyle { ChunkyButtonStyle(kind: .secondary) }
}

// MARK: - Sticker

/// Item art as a flat sticker: a bold symbol on a solid rounded-square tile, or the real photo.
struct Sticker: View {
    enum Tone { case green, lilac, bone, ink }
    let item: Item?
    var symbol: String? = nil
    var tone: Tone = .bone
    var size: CGFloat = 48

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        ZStack {
            shape.fill(fill)
            if let data = item?.photo, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: symbol ?? item?.symbol ?? "shippingbox")
                    .font(.system(size: size * 0.44, weight: .bold))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(glyph)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.ink, lineWidth: max(1.5, size / 28)))
        .accessibilityHidden(true)
    }

    private var fill: Color {
        switch tone {
        case .green: .swapGreen
        case .lilac: .lilac
        case .bone: .boneDeep
        case .ink: .ink
        }
    }

    private var glyph: Color { tone == .ink ? .bone : (tone == .bone ? .ink : .onAccentInk) }
}

// MARK: - Matte card

private struct MatteCard: ViewModifier {
    var radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Color.card, in: shape)
            .overlay {
                if scheme == .light { shape.strokeBorder(Color.ink, lineWidth: 1.5) }
            }
    }
}

extension View {
    /// White card on bone, 1.5pt ink hairline in light mode, nothing in dark. No shadow.
    func matteCard(radius: CGFloat = 26) -> some View { modifier(MatteCard(radius: radius)) }
}
