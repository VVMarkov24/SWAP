import SwiftUI

/// Warm bone canvas, with a deep green surface in dark mode.
struct GlowBackground: View {
    var strength: Double = 1

    var body: some View {
        Color.bone
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

extension View {
    func glowBackground(_ strength: Double = 1) -> some View {
        background { GlowBackground(strength: strength) }
    }
}
