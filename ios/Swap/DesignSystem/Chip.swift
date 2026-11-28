import SwiftUI

/// Outlined preference chip with a solid green selected state.
struct Chip: View {
    let title: String
    var symbol: String? = nil
    var isSelected: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol)
                        .symbolRenderingMode(.hierarchical)
                        .font(.footnote.weight(.semibold))
                }
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.onAccentInk : Color.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .background(isSelected ? Color.swapGreen : Color.card, in: .capsule)
        .overlay(Capsule().strokeBorder(Color.ink, lineWidth: 1.5))
        .sensoryFeedback(.selection, trigger: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Small static tag (not interactive), e.g. "Test participant".
struct Tag: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = .stone

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text)
        }
        .font(.system(.caption2, design: .rounded, weight: .bold))
        .foregroundStyle(text == "Test participant" ? Color.onAccentInk : tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(text == "Test participant" ? Color.lilac : Color.boneDeep, in: .rect(cornerRadius: 7))
    }
}

/// Status pill with a coloured dot.
struct StatusPill: View {
    let text: String
    var tint: Color = .emerald
    var pulsing: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
                .phaseAnimator([false, true], trigger: pulsing && !reduceMotion) { dot, on in
                    dot.opacity(pulsing && !reduceMotion && on ? 0.35 : 1)
                } animation: { _ in .easeInOut(duration: 0.9) }
            Text(text)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.ink)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.boneDeep, in: .capsule)
    }
}
