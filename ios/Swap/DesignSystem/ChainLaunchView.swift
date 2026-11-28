import SwiftUI

/// A short brand introduction. Marketplace restoration and the app's normal tasks run underneath.
struct ChainLaunchOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var startedAt = Date()
    let onFinished: () -> Void

    static let duration = 1.12
    static var shouldPresent: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-showIntro") { return true }
        if arguments.contains("-freshInstall") || arguments.contains("-designPreview") { return false }
        #endif
        return true
    }

    var body: some View {
        ZStack {
            Color.card.ignoresSafeArea()
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { context in
                let progress = reduceMotion ? 1 : min(1, max(0, context.date.timeIntervalSince(startedAt) / Self.duration))
                ChainLaunchArtwork(progress: progress)
                    .padding(48)
                    .frame(maxWidth: 420)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .task {
            startedAt = Date()
            do {
                try await Task.sleep(for: .seconds(reduceMotion ? 0 : Self.duration))
            } catch {
                onFinished()
                return
            }
            withAnimation(.easeOut(duration: 0.14)) { onFinished() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { onFinished() }
        }
    }
}

/// Pure progress-driven artwork, also used as the reference for the presentation render.
struct ChainLaunchArtwork: View {
    let progress: Double

    private var aligned: Double {
        let t = min(1, max(0, progress / 0.6))
        return 1 - pow(1 - t, 3)
    }
    private var wordmarkAmount: Double { min(1, max(0, (progress - 0.48) / 0.3)) }
    private var contactPulse: Double {
        let t = min(1, max(0, (progress - 0.55) / 0.3))
        return sin(t * .pi) * 0.035
    }

    var body: some View {
        VStack(spacing: 24) {
            ChainLinkMark(separation: 1 - aligned)
                .frame(width: 136, height: 136)
                .scaleEffect(1 + contactPulse)
            Wordmark(size: 64)
                .dynamicTypeSize(.medium)
                .opacity(wordmarkAmount)
                .offset(y: 8 * (1 - wordmarkAmount))
        }
    }
}

/// Exact paths and over/under masks from docs/assets/brand/logo-mark.svg.
/// Each component moves as a whole; the settled frame retains the approved interlace.
struct ChainLinkMark: View {
    var separation: Double = 0

    var body: some View {
        GeometryReader { proxy in
            let distance = proxy.size.width * 0.14 * separation
            ZStack {
                ChainStroke(part: .ink)
                    .rotationEffect(.degrees(-43.2))
                    .offset(x: -distance, y: distance)
                ChainStroke(part: .green)
                    .rotationEffect(.degrees(-43.2))
                    .offset(x: distance, y: -distance)
                ChainStroke(part: .bridge)
                    .rotationEffect(.degrees(-43.2))
                    .offset(x: -distance, y: distance)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

private struct ChainStroke: View {
    enum Part { case ink, green, bridge }
    let part: Part

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            context.drawLayer { layer in
                layer.stroke(path, with: .color(part == .green ? Color.swapGreen : Color.ink),
                             style: StrokeStyle(lineWidth: 8.5, lineCap: .round, lineJoin: .round))
                if part != .bridge {
                    layer.blendMode = .destinationOut
                    layer.stroke(gaps, with: .color(.black),
                                 style: StrokeStyle(lineWidth: 15, lineCap: .round))
                }
            }
        }
    }

    private var path: Path {
        Path { p in
            switch part {
            case .ink:
                p.move(to: CGPoint(x: 30, y: 35))
                p.addLine(to: CGPoint(x: 43, y: 35))
                p.addCurve(to: CGPoint(x: 58, y: 50), control1: CGPoint(x: 51.3, y: 35), control2: CGPoint(x: 58, y: 41.7))
                p.addCurve(to: CGPoint(x: 43, y: 65), control1: CGPoint(x: 58, y: 58.3), control2: CGPoint(x: 51.3, y: 65))
                p.addLine(to: CGPoint(x: 30, y: 65))
                p.addCurve(to: CGPoint(x: 15, y: 50), control1: CGPoint(x: 21.7, y: 65), control2: CGPoint(x: 15, y: 58.3))
                p.addCurve(to: CGPoint(x: 30, y: 35), control1: CGPoint(x: 15, y: 41.7), control2: CGPoint(x: 21.7, y: 35))
                p.closeSubpath()
            case .green:
                p.move(to: CGPoint(x: 57, y: 35))
                p.addLine(to: CGPoint(x: 70, y: 35))
                p.addCurve(to: CGPoint(x: 85, y: 50), control1: CGPoint(x: 78.3, y: 35), control2: CGPoint(x: 85, y: 41.7))
                p.addCurve(to: CGPoint(x: 70, y: 65), control1: CGPoint(x: 85, y: 58.3), control2: CGPoint(x: 78.3, y: 65))
                p.addLine(to: CGPoint(x: 57, y: 65))
                p.addCurve(to: CGPoint(x: 42, y: 50), control1: CGPoint(x: 48.7, y: 65), control2: CGPoint(x: 42, y: 58.3))
                p.addCurve(to: CGPoint(x: 57, y: 35), control1: CGPoint(x: 42, y: 41.7), control2: CGPoint(x: 48.7, y: 35))
                p.closeSubpath()
            case .bridge:
                p.move(to: CGPoint(x: 58, y: 50))
                p.addCurve(to: CGPoint(x: 43, y: 65), control1: CGPoint(x: 58, y: 58.3), control2: CGPoint(x: 51.3, y: 65))
            }
        }
    }

    private var gaps: Path {
        Path { p in
            if part == .ink {
                p.move(to: CGPoint(x: 42, y: 50))
                p.addCurve(to: CGPoint(x: 57, y: 35), control1: CGPoint(x: 42, y: 41.7), control2: CGPoint(x: 48.7, y: 35))
            }
            p.move(to: CGPoint(x: 57.1, y: 55))
            p.addCurve(to: CGPoint(x: 45, y: 64.9), control1: CGPoint(x: 55, y: 61), control2: CGPoint(x: 50, y: 64.2))
        }
    }
}
