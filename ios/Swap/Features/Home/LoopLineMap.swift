import SwiftUI
import SwapCore

/// One person on the loop, in cycle order starting with me: `stations[i]` gives to `stations[i + 1]`.
struct LoopStation: Identifiable, Equatable {
    let id: UUID
    let name: String
    let isMe: Bool
    let isTest: Bool
    let decision: Decision?
    /// What this person hands to the next station.
    let gives: Item?
    /// True when the next station is me, so this leg is what I get.
    let givesToMe: Bool
}

extension SwapStore {
    func loopStations(_ p: Proposal) -> [LoopStation] {
        guard let me else { return [] }
        var order: [UUID] = [me.id]
        while order.count < p.size, let next = p.leg(givenBy: order.last!)?.receiver, next != me.id { order.append(next) }
        return order.map { id in
            let leg = p.leg(givenBy: id)
            let person = participant(id)
            return LoopStation(
                id: id,
                name: id == me.id ? "You" : (person?.name.components(separatedBy: " ").first ?? "Someone"),
                isMe: id == me.id,
                isTest: person?.isTestParticipant ?? false,
                decision: p.decisions[id],
                gives: leg.flatMap { item($0.item) },
                givesToMe: leg?.receiver == me.id)
        }
    }
}

// MARK: - Track geometry

/// A metro-style loop: rounded rectangle that starts and ends at the middle of its left edge, clockwise.
struct LoopTrack: Shape {
    var radius: CGFloat = 52

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.width / 2, rect.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: r)
        p.closeSubpath()
        return p
    }

    enum Side { case left, top, right, bottom }

    static func inner(_ size: CGSize, _ e: EdgeInsets) -> CGRect {
        CGRect(x: e.leading, y: e.top, width: size.width - e.leading - e.trailing, height: size.height - e.top - e.bottom)
    }

    /// Path fraction of a point `u` (0...1) along one straight side. Top runs left to right, right runs
    /// top to bottom, bottom runs right to left.
    func fraction(_ side: Side, _ u: CGFloat, in rect: CGRect) -> CGFloat {
        let r = min(radius, rect.width / 2, rect.height / 2)
        let half = rect.height / 2 - r, arc = CGFloat.pi * r / 2
        let across = rect.width - 2 * r, down = rect.height - 2 * r
        let total = 2 * half + 4 * arc + 2 * across + down
        let s: CGFloat = switch side {
        case .left: 0
        case .top: half + arc + u * across
        case .right: half + 2 * arc + across + u * down
        case .bottom: half + 3 * arc + across + down + u * across
        }
        return s / total
    }

    /// Where stations sit for a loop of `count` people: always me first at the left, the rest spread so no
    /// station lands on a curve.
    static func layout(_ count: Int) -> [(Side, CGFloat)] {
        switch count {
        case ...2: [(.left, 0), (.right, 0.5)]
        case 3: [(.left, 0), (.top, 0.74), (.bottom, 0.26)]
        case 4: [(.left, 0), (.top, 0.5), (.right, 0.5), (.bottom, 0.5)]
        default: [(.left, 0), (.top, 0.28), (.top, 0.8), (.bottom, 0.2), (.bottom, 0.72)]
        }
    }

    func point(at fraction: CGFloat, in rect: CGRect) -> CGPoint {
        let f = fraction.truncatingRemainder(dividingBy: 1)
        guard f > 0.0005 else { return CGPoint(x: rect.minX, y: rect.midY) }
        return path(in: rect).trimmedPath(from: 0, to: f).currentPoint ?? CGPoint(x: rect.minX, y: rect.midY)
    }
}

// MARK: - Map

struct LoopMapCard: View {
    let stations: [LoopStation]
    let place: String?
    let travelling: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("\(stations.count)-person loop")
                    .font(.rounded(16, .heavy))
                    .foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let place {
                    Text(place).font(.footnote).foregroundStyle(Color.stone).lineLimit(1)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            LoopLineMap(stations: stations, travelling: travelling)
        }
        .matteCard()
    }
}

/// The signature: my loop drawn like a metro line, people as stations and each leg carrying its item.
struct LoopLineMap: View {
    let stations: [LoopStation]
    /// Slowly sends one sticker at a time along its leg while decisions are open.
    var travelling: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var drawn: CGFloat = 0
    @State private var appeared = false

    private let track = LoopTrack()
    private let inset = EdgeInsets(top: 22, leading: 34, bottom: 26, trailing: 30)

    private var usesParticipantList: Bool { stations.count > 3 || dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        VStack(spacing: usesParticipantList ? 14 : 0) {
            GeometryReader { geo in
                let rect = LoopTrack.inner(geo.size, inset)
                let fractions = TrackLayout.fractions(track, count: stations.count, rect: rect)
                ZStack(alignment: .topLeading) {
                    track.trim(from: 0, to: drawn)
                        .stroke(Color.swapGreen, style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
                        .padding(inset)

                    stickers(rect: rect, fractions: fractions)

                    ForEach(Array(stations.enumerated()), id: \.element.id) { index, station in
                        let f = fractions[index]
                        Group {
                            if usesParticipantList {
                                stationMarker(station)
                            } else {
                                StationView(station: station, side: TrackLayout.side(index, count: stations.count))
                            }
                        }
                        .scaleEffect(appeared ? 1 : 0.01, anchor: .center)
                        .opacity(appeared ? 1 : 0)
                        .animation(reduceMotion ? Motion.reduced
                                   : .spring(response: 0.34, dampingFraction: 0.52).delay(Double(f) * drawSeconds),
                                   value: appeared)
                        .position(track.point(at: f, in: rect))
                    }
                }
            }
            .frame(height: usesParticipantList ? 142 : 194)

            if usesParticipantList {
                participantList
            }
        }
        .onAppear {
            guard drawn == 0 else { return }
            if reduceMotion {
                withAnimation(Motion.reduced) { drawn = 1; appeared = true }
            } else {
                withAnimation(.timingCurve(0.25, 0.8, 0.3, 1, duration: drawSeconds)) { drawn = 1 }
                appeared = true
            }
        }
        .accessibilityElement(children: usesParticipantList ? .contain : .ignore)
        .accessibilityLabel(usesParticipantList ? "Trade order for loop of \(stations.count) people" : accessibilitySummary)
    }

    private var drawSeconds: Double {
        #if DEBUG
        let slow = UserDefaults.standard.double(forKey: "loopDrawSeconds")
        if slow > 0 { return slow }
        #endif
        return 1.1
    }

    @ViewBuilder
    private func stickers(rect: CGRect, fractions: [CGFloat]) -> some View {
        TimelineView(.animation(paused: !travelling || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack(alignment: .topLeading) {
                ForEach(Array(stations.enumerated()), id: \.element.id) { index, station in
                    let (start, end) = TrackLayout.leg(index, fractions)
                    let (u, alpha) = travel(leg: index, t: t)
                    let f = start + (end - start) * u
                    let mid = start + (end - start) / 2
                    Sticker(item: station.gives,
                            tone: station.isMe ? .green : (station.givesToMe ? .lilac : .bone),
                            size: 38)
                        .opacity(alpha)
                        // Pops in as the drawing line reaches the middle of its leg.
                        .scaleEffect(appeared ? 1 : 0.2)
                        .opacity(appeared ? 1 : 0)
                        .animation(reduceMotion ? Motion.reduced
                                   : .spring(response: 0.3, dampingFraction: 0.55).delay(Double(mid) * drawSeconds * 0.8),
                                   value: appeared)
                        .position(track.point(at: f, in: rect))
                }
            }
        }
    }

    /// Position (0...1 along the leg) and opacity for a leg's sticker. Resting stickers sit mid-leg; the
    /// active one glides to the receiver, fades, reappears at the giver and glides back to the middle.
    private func travel(leg: Int, t: TimeInterval) -> (CGFloat, Double) {
        guard travelling, !reduceMotion, stations.count > 1 else { return (0.5, 1) }
        let slot = 3.4, active = Int(t / slot) % stations.count
        guard active == leg else { return (0.5, 1) }
        let phase = (t / slot).truncatingRemainder(dividingBy: 1)
        let ease = { (x: Double) in x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
        if phase < 0.5 {
            let x = phase / 0.5
            return (0.5 + 0.4 * ease(x), x > 0.8 ? (1 - x) / 0.2 : 1)
        }
        let x = (phase - 0.5) / 0.5
        return (0.1 + 0.4 * ease(x), x < 0.2 ? x / 0.2 : 1)
    }

    private var accessibilitySummary: String {
        let chain = stations.map { s in
            "\(s.name) gives \(s.gives?.title ?? "an item")\(s.isTest ? ", test participant" : "")"
        }
        return "Loop of \(stations.count) people. " + chain.joined(separator: ". ")
    }

    private var participantList: some View {
        VStack(spacing: 0) {
            Text("In trade order")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.stone)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 4)

            ForEach(Array(stations.enumerated()), id: \.element.id) { index, station in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(station.isMe ? Color.onAccentInk : Color.ink)
                        .frame(minWidth: 28, minHeight: 28)
                        .fixedSize()
                        .background(station.isMe ? Color.emerald : Color.boneDeep, in: Circle())

                    VStack(alignment: .leading, spacing: 3) {
                        Text(station.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        if station.isTest {
                            Text("Test participant")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.stone)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(giveDescription(for: station, at: index))
                            .font(.footnote)
                            .foregroundStyle(Color.stone)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(decisionDescription(for: station))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(station.decision == .accepted ? Color.emerald : Color.stone)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)

                if index < stations.count - 1 {
                    Rectangle()
                        .fill(Color.ink.opacity(0.08))
                        .frame(height: 1)
                        .padding(.leading, 40)
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private func stationMarker(_ station: LoopStation) -> some View {
        Circle()
            .fill(station.isMe ? Color.ink : (station.decision == .accepted ? Color.swapGreen : Color.card))
            .overlay(Circle().strokeBorder(Color.ink, lineWidth: station.isMe ? 0 : 4.5))
            .overlay {
                if station.isMe { Circle().fill(Color.swapGreen).frame(width: 10, height: 10) }
            }
            .frame(width: station.isMe ? 30 : 24, height: station.isMe ? 30 : 24)
            .accessibilityHidden(true)
    }

    private func giveDescription(for station: LoopStation, at index: Int) -> String {
        let next = stations[(index + 1) % stations.count].name
        let item = station.gives?.title ?? "an item"
        return "Gives \(item) to \(next)"
    }

    private func decisionDescription(for station: LoopStation) -> String {
        switch station.decision {
        case .accepted: "Accepted"
        case .declined: "Declined"
        case .pending, nil: "Waiting for response"
        }
    }
}

enum TrackLayout {
    static func fractions(_ track: LoopTrack, count: Int, rect: CGRect) -> [CGFloat] {
        LoopTrack.layout(count).prefix(count).map { track.fraction($0.0, $0.1, in: rect) }
    }
    /// Start and end fraction of the leg leaving station `index` (the last leg wraps back to me at 1).
    static func leg(_ index: Int, _ fractions: [CGFloat]) -> (CGFloat, CGFloat) {
        let start = fractions[index]
        let end = index + 1 < fractions.count ? fractions[index + 1] : 1
        return (start, end)
    }
    static func side(_ index: Int, count: Int) -> LoopTrack.Side {
        let layout = LoopTrack.layout(count)
        return index < layout.count ? layout[index].0 : .left
    }
}

/// A station: ink-ringed stop, larger and filled for me, green once that person accepted.
struct StationView: View {
    let station: LoopStation
    let side: LoopTrack.Side
    var compact = false

    var body: some View {
        let size: CGFloat = station.isMe ? 30 : 24
        let side = side
        Circle()
            .fill(fill)
            .overlay(Circle().strokeBorder(Color.ink, lineWidth: station.isMe ? 0 : 4.5))
            .overlay {
                if station.isMe { Circle().fill(Color.swapGreen).frame(width: 10, height: 10) }
            }
            .frame(width: size, height: size)
            .overlay(alignment: labelAlignment) {
                label
                    .frame(width: compact ? 74 : nil)
                    .fixedSize(horizontal: !compact, vertical: true)
                    .alignmentGuide(labelAlignment.horizontal) { d in Self.labelX(d, side, size) }
                    .alignmentGuide(labelAlignment.vertical) { d in Self.labelY(d, side, size) }
            }
    }

    private var fill: Color {
        if station.isMe { return .ink }
        return station.decision == .accepted ? .swapGreen : .card
    }

    private var label: some View {
        VStack(alignment: textAlignment, spacing: 3) {
            Text(station.name)
                .font(.rounded(16, .heavy))
                .foregroundStyle(Color.ink)
                .lineLimit(compact ? 1 : nil)
                .minimumScaleFactor(0.8)
            if station.isTest {
                Text("Test participant")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.onAccentInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.lilac, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
    }

    // Labels sit inside the loop, away from the line.
    private var labelAlignment: Alignment {
        switch side {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }
    private var textAlignment: HorizontalAlignment {
        switch side {
        case .left: .leading
        case .right: .trailing
        default: .center
        }
    }
    nonisolated private static func labelX(_ d: ViewDimensions, _ side: LoopTrack.Side, _ size: CGFloat) -> CGFloat {
        switch side {
        case .left: -size - 12
        case .right: d.width + size + 12
        default: d[HorizontalAlignment.center]
        }
    }
    nonisolated private static func labelY(_ d: ViewDimensions, _ side: LoopTrack.Side, _ size: CGFloat) -> CGFloat {
        switch side {
        case .top: -size - 10
        case .bottom: d.height + size + 10
        default: d[VerticalAlignment.center]
        }
    }
}

// MARK: - No loop yet

/// The planned line: a dashed ghost of the loop, a green stub from my station and, when a single pick could
/// close a loop, that item waiting at the end of the stub.
struct LoopStubMap: View {
    let mine: Item?
    let suggestion: Item?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: CGFloat = 0
    private let track = LoopTrack()
    private let inset = EdgeInsets(top: 22, leading: 34, bottom: 26, trailing: 30)

    var body: some View {
        GeometryReader { geo in
            let rect = LoopTrack.inner(geo.size, inset)
            let end = track.fraction(.top, 0.62, in: rect)
            ZStack {
                track.stroke(Color.stone.opacity(0.55), style: StrokeStyle(lineWidth: 6, lineCap: .round, dash: [0.1, 15]))
                    .padding(inset)
                track.trim(from: 0, to: end * drawn)
                    .stroke(Color.swapGreen, style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
                    .padding(inset)
                if let mine {
                    Sticker(item: mine, tone: .green, size: 38)
                        .position(track.point(at: end * 0.45, in: rect))
                        .opacity(drawn > 0 ? 1 : 0)
                        .animation(reduceMotion ? Motion.reduced : Motion.snappy.delay(0.4), value: drawn)
                }
                // Open end of the stub: the station a pick would add.
                Group {
                    if let suggestion {
                        Sticker(item: suggestion, tone: .lilac, size: 46)
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.ink, style: StrokeStyle(lineWidth: 3, dash: [5, 5]))
                            .background(Color.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .frame(width: 40, height: 40)
                            .overlay(Image(systemName: "plus").font(.system(size: 17, weight: .heavy)).foregroundStyle(Color.ink))
                    }
                }
                .scaleEffect(drawn > 0 ? 1 : 0.2)
                .opacity(drawn > 0 ? 1 : 0)
                .animation(reduceMotion ? Motion.reduced : .spring(response: 0.34, dampingFraction: 0.5).delay(0.75), value: drawn > 0)
                .position(track.point(at: end, in: rect))

                StationView(station: LoopStation(id: UUID(), name: "You", isMe: true, isTest: false,
                                                 decision: nil, gives: mine, givesToMe: false), side: .left)
                    .position(track.point(at: 0, in: rect))
            }
        }
        .frame(height: 194)
        .onAppear {
            guard drawn == 0 else { return }
            withAnimation(reduceMotion ? Motion.reduced : .timingCurve(0.25, 0.8, 0.3, 1, duration: 0.9)) { drawn = 1 }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(suggestion.map { "No loop yet. Picking \($0.title) could open one." } ?? "No loop yet.")
    }
}
