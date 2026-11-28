import SwiftUI

/// UI model for one person in a loop, in cycle order: node i gives to node i + 1.
struct RingNode: Identifiable, Hashable {
    enum State: Hashable { case pending, accepted, declined, none }
    let id: UUID
    var name: String
    var symbol: String
    var isMe: Bool = false
    var isTest: Bool = false
    var state: State = .none
}

/// The item that node i hands to node i + 1.
struct RingToken: Identifiable, Hashable {
    let id: UUID
    var symbol: String
    var title: String
}

/// The hero: people on a circle, arrows between them, and each item hopping along its leg.
///
/// Motion is a pure function of time (TimelineView + an analytic spring), so every frame is
/// deterministic: item i leaves its giver, rides its arrow with a small lift and lands in the
/// receiver, who gives a little pulse. Reduce Motion shows every item resting mid-arrow.
struct CycleRing: View {
    let nodes: [RingNode]
    let tokens: [RingToken]
    var centerValue: String? = nil
    var centerCaption: String? = nil
    var animate: Bool = true
    var showLabels: Bool = true
    /// Spoken summary; the ring is a single accessibility element.
    var accessibilitySummary: String = ""

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var epoch = Date()

    private var n: Int { max(nodes.count, 1) }
    private var moving: Bool { animate && !reduceMotion && !tokens.isEmpty }

    // Timeline (seconds)
    private let lead = 0.5        // pause before the first hop
    private let stride = 0.95     // between hop starts
    private let hold = 1.8        // rest after the last landing
    private var period: Double { lead + Double(n) * stride + hold }
    #if DEBUG
    /// `-ringTime 1.2` freezes the loop at that moment, for frame-exact screenshots.
    private static let frozenTime = UserDefaults.standard.object(forKey: "ringTime").flatMap { Double("\($0)") }
    #else
    private static let frozenTime: Double? = nil
    #endif
    private static let spring = Spring(response: 0.9, dampingRatio: 0.82)

    var body: some View {
        TimelineView(.animation(paused: !moving)) { context in
            let t = Self.frozenTime ?? (moving ? context.date.timeIntervalSince(epoch).truncatingRemainder(dividingBy: period) : 0)
            ring(at: t)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .onChange(of: nodes.map(\.id)) { epoch = Date() }
    }

    /// Progress of hop i at time t: 0 before it starts, spring towards 1 after.
    private func hop(_ i: Int, _ t: Double) -> Double {
        guard moving else { return 0.5 }
        let local = t - (lead + Double(i) * stride)
        guard local > 0 else { return 0 }
        return Self.spring.value(target: 1.0, time: local)
    }

    /// 0...1 emphasis of leg i (eases in as its item departs, out after it lands).
    private func emphasis(_ i: Int, _ t: Double) -> Double {
        guard moving else { return 1 }
        let local = t - (lead + Double(i) * stride)
        let x = local < 0 ? 1 + local / 0.15 : 1 - max(0, local - 0.7) / 0.35
        return min(max(x, 0), 1)
    }

    /// Small pulse on the receiver right after an item lands.
    private func pulse(_ node: Int, _ t: Double) -> Double {
        guard moving else { return 1 }
        let giver = (node - 1 + n) % n
        let local = t - (lead + Double(giver) * stride) - 0.5
        guard local > 0, local < 0.5 else { return 1 }
        return 1 + 0.09 * sin(.pi * local / 0.5)
    }

    private func ring(at t: Double) -> some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let ringRadius = side * 0.31
            let nodeSize = min(64, side * (nodes.count >= 5 ? 0.165 : 0.19))
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let gapDeg = Double((nodeSize / 2 + 10) / ringRadius) * 180 / .pi

            ZStack {
                Circle()
                    .stroke(Color.hairline, style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
                    .frame(width: ringRadius * 2, height: ringRadius * 2)
                    .position(center)

                // legs
                ForEach(0..<nodes.count, id: \.self) { i in
                    let e = emphasis(i, t)
                    LegArrow(center: center, radius: ringRadius,
                             startDeg: angle(i) + gapDeg, endDeg: angle(i) + 360 / Double(n) - gapDeg)
                        .stroke(Color.emerald.opacity(0.3 + 0.7 * e),
                                style: StrokeStyle(lineWidth: 2 + e, lineCap: .round, lineJoin: .round))
                }

                // items, drawn under the people
                ForEach(Array(tokens.prefix(nodes.count).enumerated()), id: \.element.id) { i, token in
                    let p = hop(i, t)
                    let arc = sin(.pi * min(max(p, 0), 1))
                    let a = (angle(i) + 360 / Double(n) * p) * .pi / 180
                    let r = ringRadius + (moving ? nodeSize * 0.24 : 0) * arc
                    TokenView(symbol: token.symbol, size: nodeSize * 0.56)
                        .scaleEffect(moving ? 0.45 + 0.65 * arc : 1)
                        .opacity(moving ? min(1, arc * 2.6) : 1)
                        .position(x: center.x + r * cos(a), y: center.y + r * sin(a))
                }

                // people
                ForEach(Array(nodes.enumerated()), id: \.element.id) { i, node in
                    let a = angle(i) * .pi / 180
                    NodeView(node: node, size: nodeSize, showLabel: false)
                        .scaleEffect(pulse(i, t))
                        .position(x: center.x + ringRadius * cos(a), y: center.y + ringRadius * sin(a))
                }

                // names on their own top layer so a passing item never covers them;
                // dropped at accessibility sizes, where the decisions list carries them
                if showLabels && !typeSize.isAccessibilitySize {
                    ForEach(Array(nodes.enumerated()), id: \.element.id) { i, node in
                        let a = angle(i) * .pi / 180
                        if !node.isMe {
                            NodeLabel(node: node)
                                .position(x: center.x + ringRadius * cos(a),
                                          y: center.y + ringRadius * sin(a) + nodeSize / 2 + 20)
                        }
                    }
                }

                if let centerValue {
                    VStack(spacing: 0) {
                        Text(centerValue)
                            .font(.system(size: side * 0.16, weight: .semibold, design: .serif))
                            .foregroundStyle(Color.ink)
                            .contentTransition(.numericText())
                        if let centerCaption {
                            Text(centerCaption)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.stone)
                                .textCase(.uppercase)
                                .tracking(1.2)
                        }
                    }
                    .position(center)
                }
            }
        }
    }

    private func angle(_ i: Int) -> Double { -90 + Double(i) * 360 / Double(n) }
}

/// Arc along the ring with a rounded arrowhead at its end.
private struct LegArrow: Shape {
    let center: CGPoint
    let radius: CGFloat
    let startDeg: Double
    let endDeg: Double

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let steps = 32
        for i in 0...steps {
            let a = (startDeg + (endDeg - startDeg) * Double(i) / Double(steps)) * .pi / 180
            let pt = CGPoint(x: center.x + radius * cos(a), y: center.y + radius * sin(a))
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        let a = endDeg * .pi / 180
        let tip = CGPoint(x: center.x + radius * cos(a), y: center.y + radius * sin(a))
        let dir = CGPoint(x: -sin(a), y: cos(a))       // direction of travel
        let nrm = CGPoint(x: cos(a), y: sin(a))        // outward normal
        let len: CGFloat = 7, wing: CGFloat = 5
        p.move(to: CGPoint(x: tip.x - dir.x * len + nrm.x * wing, y: tip.y - dir.y * len + nrm.y * wing))
        p.addLine(to: tip)
        p.addLine(to: CGPoint(x: tip.x - dir.x * len - nrm.x * wing, y: tip.y - dir.y * len - nrm.y * wing))
        return p
    }
}

private struct TokenView: View {
    let symbol: String
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Color.onAccent)
            .frame(width: size, height: size)
            .background(Circle().fill(Color.emerald))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
            .shadow(color: Color.evergreen.opacity(0.25), radius: 6, y: 3)
    }
}

private struct NodeLabel: View {
    let node: RingNode
    var body: some View {
        VStack(spacing: 1) {
            Text(node.name)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.ink)
            if node.isTest {
                Text("Test participant")
                    .font(.caption2)
                    .foregroundStyle(Color.stone)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.pearl.opacity(0.9), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct NodeView: View {
    let node: RingNode
    let size: CGFloat
    let showLabel: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
                Group {
                    if node.isMe {
                        Text("You")
                            .font(.system(size: size * 0.26, weight: .bold))
                            .foregroundStyle(Color.onAccent)
                    } else {
                        Image(systemName: node.symbol)
                            .font(.system(size: size * 0.36, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.emerald)
                    }
                }
                .frame(width: size, height: size)
                .background(Circle().fill(node.isMe ? Color.emerald : Color.pearl))
                .glassEffect(.regular, in: .circle)

                badge
                    .offset(x: 3, y: 3)
        }
        .overlay(alignment: .top) {
            if showLabel && !node.isMe {
                VStack(spacing: 1) {
                    Text(node.isMe ? "You" : node.name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.ink)
                    if node.isTest {
                        Text("Test participant")
                            .font(.caption2)
                            .foregroundStyle(Color.stone)
                    }
                }
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.pearl.opacity(0.88), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .offset(y: size + 4)
            }
        }
    }

    @ViewBuilder private var badge: some View {
        switch node.state {
        case .accepted:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: size * 0.3))
                .foregroundStyle(Color.onAccent, Color.jade)
                .background(Circle().fill(Color.paper).padding(2))
                .transition(.scale.combined(with: .opacity))
        case .declined:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: size * 0.3))
                .foregroundStyle(Color.white, Color.clay)
                .background(Circle().fill(Color.paper).padding(2))
                .transition(.scale.combined(with: .opacity))
        case .pending:
            Image(systemName: "ellipsis.circle.fill")
                .font(.system(size: size * 0.3))
                .foregroundStyle(Color.stone, Color.paper)
                .symbolEffect(.pulse, options: .repeating)
                .transition(.scale.combined(with: .opacity))
        case .none:
            EmptyView()
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
