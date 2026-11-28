import SwiftUI

/// The approved 07B mark, using the original light and dark chain artwork.
struct LogoMark: View {
    var size: CGFloat = 96
    var rotation: Double = 0
    var drawn: Bool = true
    var onDark: Bool? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image("ChainLink")
            .resizable()
            .scaledToFit()
            .environment(\.colorScheme, onDark.map { $0 ? .dark : .light } ?? colorScheme)
            .frame(width: size, height: size)
            .rotationEffect(.degrees(rotation))
            .scaleEffect(drawn ? 1 : 0.75)
            .opacity(drawn ? 1 : 0)
            .motion(Motion.bouncy, value: drawn)
            .accessibilityHidden(true)
    }
}

struct Wordmark: View {
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 34

    init(size: CGFloat = 34) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
    }

    var body: some View {
        Text(verbatim: "swap")
            .font(.system(size: size, weight: .black, design: .rounded))
            .tracking(-0.025 * size)
            .foregroundStyle(Color.ink)
            .accessibilityLabel("Swap")
    }
}

private extension VerticalAlignment {
    enum BrandCenter: AlignmentID {
        static func defaultValue(in dimensions: ViewDimensions) -> CGFloat {
            dimensions[VerticalAlignment.center]
        }
    }

    static let brandCenter = VerticalAlignment(BrandCenter.self)
}

/// Matches the approved spacing and aligns the chain to the lowercase letter bodies.
struct BrandLockup: View {
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 34

    init(size: CGFloat = 30) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
    }

    var body: some View {
        HStack(alignment: .brandCenter, spacing: size * 0.176) {
            LogoMark(size: size * 0.75)
            Text(verbatim: "swap")
                .font(.system(size: size, weight: .black, design: .rounded))
                .tracking(-0.025 * size)
                .foregroundStyle(Color.ink)
                .alignmentGuide(.brandCenter) { dimensions in
                    dimensions[.firstTextBaseline] - size * 0.28
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Swap")
    }
}

/// A route around the chain mark indicates work in progress.
struct WorkingLogo: View {
    var size: CGFloat = 120
    var isWorking: Bool
    @State private var rotation: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LogoMark(size: size * 0.68)
            .frame(width: size, height: size)
            .overlay {
                if isWorking {
                    Circle().trim(from: 0, to: 0.72)
                        .stroke(Color.swapGreen, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(rotation))
                        .accessibilityHidden(true)
                }
            }
            .task(id: isWorking) {
                guard isWorking, !reduceMotion else { return }
                while !Task.isCancelled {
                    withAnimation(Motion.settle) { rotation += 180 }
                    try? await Task.sleep(for: .milliseconds(720))
                }
            }
    }
}
