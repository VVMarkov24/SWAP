import SwiftUI

/// A green station in an ink ring, matching the Loop Line home wordmark.
struct LogoMark: View {
    var size: CGFloat = 96
    var rotation: Double = 0
    var drawn: Bool = true
    var onDark: Bool? = nil

    var body: some View {
        Circle()
            .fill(Color.ink)
            .overlay {
                Circle().fill(Color.swapGreen)
                    .padding(size * 0.22)
            }
            .frame(width: size, height: size)
            .scaleEffect(drawn ? 1 : 0.75)
            .opacity(drawn ? 1 : 0)
            .motion(Motion.bouncy, value: drawn)
            .accessibilityHidden(true)
    }
}

struct Wordmark: View {
    var size: CGFloat = 34
    var body: some View {
        Text(verbatim: "swap")
            .font(.system(size: size, weight: .black, design: .rounded))
            .tracking(-0.04 * size)
            .foregroundStyle(Color.ink)
            .accessibilityLabel("swap")
    }
}

/// A route around the station mark indicates work in progress.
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
