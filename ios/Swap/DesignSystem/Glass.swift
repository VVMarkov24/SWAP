import SwiftUI

/// Shared content card using the selected Loop Line matte surface.
struct GlassCard<Content: View>: View {
    var padding: CGFloat = Space.l
    var radius: CGFloat = Radius.card
    var tint: Color? = nil
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .matteCard(radius: radius)
    }
}

extension View {
    func glassCard(radius: CGFloat = Radius.card, tint: Color? = nil) -> some View {
        matteCard(radius: radius)
    }

    func primaryAction() -> some View {
        buttonStyle(.chunky)
    }

    func secondaryAction() -> some View {
        buttonStyle(.chunkySecondary)
    }

    func destructiveAction() -> some View {
        buttonStyle(.chunkySecondary)
            .tint(.clay)
    }
}

struct ActionLabel: View {
    let title: LocalizedStringKey
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: Space.xs) {
            if let symbol { Image(systemName: symbol).font(.body.weight(.bold)) }
            Text(title).font(.system(.body, design: .rounded, weight: .heavy))
        }
        .frame(maxWidth: .infinity)
    }
}
