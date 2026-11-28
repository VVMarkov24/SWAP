import SwiftUI

// The locked swap mark (Brand/logo-mark.svg, viewBox 100): two chunky arrows forming a
// clockwise circle. Top arc runs 200° → 320° on r = 28 about (50, 50); the bottom arrow is
// the same geometry rotated 180°.

/// Top arc of the mark, sampled so it can be trimmed for the draw-in.
struct LogoArc: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 100
        let ox = rect.midX - 50 * s, oy = rect.midY - 50 * s
        var p = Path()
        let steps = 48
        for i in 0...steps {
            let deg = 200.0 + 120.0 * Double(i) / Double(steps)
            let a = deg * .pi / 180
            let pt = CGPoint(x: ox + (50 + 28 * cos(a)) * s, y: oy + (50 + 28 * sin(a)) * s)
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        return p
    }
}

/// Filled head of the top arrow.
struct LogoHead: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 100
        let ox = rect.midX - 50 * s, oy = rect.midY - 50 * s
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var p = Path()
        p.move(to: pt(79.81, 41.96))
        p.addLine(to: pt(80.64, 24.28))
        p.addLine(to: pt(62.26, 39.72))
        p.closeSubpath()
        return p
    }
}

/// The mark. `rotation` is in degrees: add 180 per "turn" and animate with a spring so the
/// arrows swing round and settle. `drawn` false → true plays the draw-in.
struct LogoMark: View {
    var size: CGFloat = 96
    var rotation: Double = 0
    var drawn: Bool = true
    /// Force the light-on-dark palette (used on the evergreen hero tiles).
    var onDark: Bool? = nil

    @Environment(\.colorScheme) private var scheme

    private var deep: Color {
        (onDark ?? (scheme == .dark)) ? Color(light: 0xFFFFFF, dark: 0xEEF3F0) : Color(uiColor: UIColor(hex: 0x0E4A38))
    }
    private var light: Color {
        (onDark ?? (scheme == .dark)) ? .brandMint : Color(uiColor: UIColor(hex: 0x2FB383))
    }

    var body: some View {
        ZStack {
            arrow(deep, delay: 0)
            arrow(light, delay: 0.12).rotationEffect(.degrees(180))
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(rotation))
        .accessibilityHidden(true)
    }

    private func arrow(_ color: Color, delay: Double) -> some View {
        let s = size / 100
        return ZStack {
            LogoArc()
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(color, style: StrokeStyle(lineWidth: 12.5 * s, lineCap: .round))
                .motion(Motion.smooth.delay(delay), value: drawn)
            LogoHead()
                .fill(color)
                .overlay(LogoHead().stroke(color, style: StrokeStyle(lineWidth: 4 * s, lineJoin: .round)))
                .scaleEffect(drawn ? 1 : 0.2, anchor: UnitPoint(x: 0.72, y: 0.34))
                .opacity(drawn ? 1 : 0)
                .motion(Motion.bouncy.delay(delay + 0.32), value: drawn)
        }
    }
}

/// "swap" wordmark: lowercase, SF Pro Display Bold, tracking −4%.
struct Wordmark: View {
    var size: CGFloat = 34
    var body: some View {
        Text(verbatim: "swap")
            .font(.wordmark(size: size))
            .tracking(-0.04 * size)
            .foregroundStyle(Color.ink)
            .accessibilityLabel("swap")
    }
}

/// Logo that ratchets 180° per step with a settling spring, e.g. while searching.
struct WorkingLogo: View {
    var size: CGFloat = 120
    var isWorking: Bool
    @State private var rotation: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LogoMark(size: size, rotation: rotation)
            .task(id: isWorking) {
                guard isWorking, !reduceMotion else { return }
                while !Task.isCancelled {
                    withAnimation(Motion.settle) { rotation += 180 }
                    try? await Task.sleep(for: .milliseconds(720))
                }
            }
    }
}
