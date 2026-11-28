import SwiftUI

/// Content card on Liquid Glass with a faint paper wash so text stays legible over the glow.
struct GlassCard<Content: View>: View {
    var padding: CGFloat = Space.l
    var radius: CGFloat = Radius.card
    var tint: Color? = nil
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(radius: radius, tint: tint)
    }
}

extension View {
    func glassCard(radius: CGFloat = Radius.card, tint: Color? = nil) -> some View {
        modifier(GlassCardModifier(radius: radius, tint: tint))
    }

    /// Full-width primary action: Liquid Glass prominent, tinted evergreen.
    func primaryAction() -> some View {
        buttonStyle(.glassProminent)
            .tint(.actionFill)
            .controlSize(.extraLarge)
    }

    /// Secondary action: clear glass.
    func secondaryAction() -> some View {
        buttonStyle(.glass)
            .tint(.ink)
            .controlSize(.extraLarge)
    }

    /// Destructive action, the only place clay appears.
    func destructiveAction() -> some View {
        buttonStyle(.glass)
            .tint(.clay)
            .controlSize(.extraLarge)
    }
}

private struct GlassCardModifier: ViewModifier {
    let radius: CGFloat
    let tint: Color?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(Color.paper.opacity(scheme == .dark ? 0.35 : 0.55))
            }
            .glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: shape)
    }
}

/// Full-width label used inside primary / secondary buttons.
struct ActionLabel: View {
    let title: LocalizedStringKey
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: Space.xs) {
            if let symbol { Image(systemName: symbol).font(.body.weight(.semibold)) }
            Text(title).font(.body.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
    }
}
