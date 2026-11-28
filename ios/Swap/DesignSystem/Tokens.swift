import SwiftUI
import UIKit

// Brand colour tokens (docs/SPEC.md). Light / dark values resolve per trait.

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

extension ShapeStyle where Self == Color {
    static var evergreen: Color { Color(light: 0x0B3D2E, dark: 0x0B3D2E) }
    static var emerald: Color { Color(light: 0x157A5C, dark: 0x2FB383) }
    static var jade: Color { Color(light: 0x2FB383, dark: 0x3FCF9A) }
    /// Spec "mint". Named brandMint because SwiftUI already ships `Color.mint`.
    static var brandMint: Color { Color(light: 0x9EE8C8, dark: 0x9EE8C8) }
    static var pearl: Color { Color(light: 0xF2EFE6, dark: 0x0D1712) }
    static var paper: Color { Color(light: 0xFFFFFF, dark: 0x16231C) }
    static var ink: Color { Color(light: 0x0D1712, dark: 0xF2EFE6) }
    static var stone: Color { Color(light: 0x6B6F68, dark: 0x9AA39C) }
    static var hairline: Color { Color(light: 0xE1E7E2, dark: 0x1F2E28) }
    static var clay: Color { Color(light: 0xC8553D, dark: 0xC8553D) }

    // Loop Line: matte, flat surfaces with one strong green and one lilac.
    static var bone: Color { Color(light: 0xF2EFE6, dark: 0x0D1712) }
    /// Sticker tile and quiet fills on bone.
    static var boneDeep: Color { Color(light: 0xE3DECF, dark: 0x24342B) }
    static var card: Color { Color(light: 0xFFFFFF, dark: 0x16231C) }
    /// The one strong accent: primary actions and the loop line.
    static var swapGreen: Color { Color(light: 0x00A862, dark: 0x1ED67F) }
    /// Bottom edge of chunky green buttons.
    static var swapGreenEdge: Color { Color(light: 0x00774A, dark: 0x12A15E) }
    /// Secondary accent: what you get, other people.
    static var lilac: Color { Color(light: 0xB9B2FF, dark: 0x9F97FF) }
    /// Text on swapGreen and lilac (ink beats white on both: 5.9:1 on #00A862).
    static var onAccentInk: Color { Color(light: 0x0D1712, dark: 0x0D1712) }

    /// Fill for prominent actions: evergreen in light, a lifted emerald in dark so the
    /// button separates from the near-black background while white text stays above 4.5:1.
    static var actionFill: Color { Color(light: 0x0B3D2E, dark: 0x157A5C) }
    /// Text on emerald / jade fills.
    static var onAccent: Color { Color(light: 0xFFFFFF, dark: 0x04130D) }
}

// MARK: - Type

extension Font {
    /// Rounded display typography shared by the app.
    static func serif(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> Font {
        .system(style, design: .rounded, weight: weight == .semibold ? .heavy : weight)
    }

    /// Loop Line headlines and numbers: SF Pro Rounded, heavy and tight.
    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .heavy, relativeTo style: Font.TextStyle = .body) -> Font {
        .system(size: UIFontMetrics(forTextStyle: style.uiKit).scaledValue(for: size), weight: weight, design: .rounded)
    }

    /// The lowercase wordmark: SF Pro Display Bold.
    static func wordmark(size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .default)
    }
}

private extension Font.TextStyle {
    var uiKit: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}

// MARK: - Spacing (8pt scale)

enum Space {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let s: CGFloat = 12
    static let m: CGFloat = 16
    static let l: CGFloat = 24
    static let xl: CGFloat = 32
    static let xxl: CGFloat = 48
    /// Horizontal page margin.
    static let page: CGFloat = 20
}

enum Radius {
    static let card: CGFloat = 28
    static let tile: CGFloat = 22
    static let small: CGFloat = 14
}

// MARK: - Motion. Springs only.

enum Motion {
    static let snappy = Animation.snappy(duration: 0.32)
    static let smooth = Animation.smooth(duration: 0.45)
    static let bouncy = Animation.bouncy(duration: 0.55, extraBounce: 0.1)
    static let settle = Animation.spring(response: 0.7, dampingFraction: 0.72)
    /// Full turn of the mark (360° so the deep arrow comes back to the top) with a soft overshoot.
    static let spin = Animation.spring(response: 1.0, dampingFraction: 0.68)
    static let hop = Animation.spring(response: 0.62, dampingFraction: 0.78)
    /// Reduce Motion: a short cross-fade instead of movement.
    static let reduced = Animation.easeOut(duration: 0.2)

    static func pick(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

/// Implicit animation that becomes a short fade under Reduce Motion.
private struct MotionAnimation<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.animation(reduceMotion ? Motion.reduced : animation, value: value)
    }
}

extension View {
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(MotionAnimation(animation: animation, value: value))
    }

    /// Pearl fade behind a pinned action bar so scrolled content never shows through the buttons.
    func actionBarBacking() -> some View {
        padding(.top, Space.l)
            .background(alignment: .bottom) {
                LinearGradient(stops: [.init(color: Color.pearl.opacity(0), location: 0),
                                       .init(color: Color.pearl.opacity(0.96), location: 0.3),
                                       .init(color: Color.pearl, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
            }
    }
}

/// `withAnimation` that honours Reduce Motion globally.
@MainActor
func withMotion<Result>(_ animation: Animation = Motion.smooth, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(Motion.pick(animation, reduceMotion: UIAccessibility.isReduceMotionEnabled), body)
}
