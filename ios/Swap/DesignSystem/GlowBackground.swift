import SwiftUI

/// Pearl canvas with a quiet emerald to mint glow so glass has something to refract.
struct GlowBackground: View {
    var strength: Double = 1
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let pearl = Color.pearl
        let emerald = Color.emerald.opacity((dark ? 0.30 : 0.20) * strength)
        let mint = Color.brandMint.opacity((dark ? 0.10 : 0.42) * strength)
        let jade = Color.jade.opacity((dark ? 0.12 : 0.10) * strength)
        MeshGradient(
            width: 3, height: 3,
            points: [
                [0, 0], [0.55, 0], [1, 0],
                [0, 0.45], [0.6, 0.5], [1, 0.4],
                [0, 1], [0.45, 1], [1, 1],
            ],
            colors: [
                emerald.mix(with: pearl, by: 0.0), mint, pearl,
                pearl, pearl, mint,
                pearl, jade, pearl,
            ],
            background: pearl
        )
        .background(pearl)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension View {
    /// Places the brand glow behind a screen.
    func glowBackground(_ strength: Double = 1) -> some View {
        background { GlowBackground(strength: strength) }
    }
}
