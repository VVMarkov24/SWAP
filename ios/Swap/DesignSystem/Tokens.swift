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
    static var pearl: Color { Color(light: 0xF4F6F3, dark: 0x06110D) }
    static var paper: Color { Color(light: 0xFFFFFF, dark: 0x0E1C17) }
    static var ink: Color { Color(light: 0x0B1A15, dark: 0xEEF3F0) }
    static var stone: Color { Color(light: 0x5E6B65, dark: 0x9AA8A1) }
    static var hairline: Color { Color(light: 0xE1E7E2, dark: 0x1F2E28) }
    static var clay: Color { Color(light: 0xB5483A, dark: 0xE0705F) }

    /// Fill for prominent actions: evergreen in light, a lifted emerald in dark so the
    /// button separates from the near-black background while white text stays above 4.5:1.
    static var actionFill: Color { Color(light: 0x0B3D2E, dark: 0x157A5C) }
    /// Text on emerald / jade fills.
    static var onAccent: Color { Color(light: 0xFFFFFF, dark: 0x04130D) }
}

// MARK: - Type

extension Font {
    /// New York, the luxury note: large titles and hero numbers only.
    static func serif(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> Font {
        .system(style, design: .serif, weight: weight)
    }

    /// The lowercase wordmark: SF Pro Display Bold.
    static func wordmark(size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .default)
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
