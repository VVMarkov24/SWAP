import SwiftUI
import SwapCore

/// What I give and get, torn like a ticket: details on top, decisions and actions on the stub.
struct SwapTicket: View {
    let proposal: Proposal
    let stations: [LoopStation]
    var onAccept: () -> Void = {}
    var onDecline: () -> Void = {}
    var onOpen: () -> Void = {}
    var acceptTitle = "Accept swap"
    var acceptMessage = "Accepting commits you to the whole loop. Nothing moves until everyone says yes."
    var openTitle = "Open handover"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var notchY: CGFloat = 200
    @State private var landed = false

    private var me: LoopStation? { stations.first(where: \.isMe) }
    private var giver: LoopStation? { stations.first(where: \.givesToMe) }
    private var isPast: Bool { proposal.status == .completed }

    var body: some View {
        let shape = TicketShape(notchY: notchY)
        VStack(spacing: 0) {
            details
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { notchY = $0 }
            Perforation()
                .padding(.horizontal, 22)
            stub
        }
        .background(Color.card, in: shape)
        .overlay(shape.stroke(Color.ink, lineWidth: scheme == .light ? 1.5 : 0))
        .overlay(alignment: .topTrailing) {
            if let stamp = stampText {
                StampView(text: stamp)
                    .scaleEffect(landed ? 1 : (reduceMotion ? 1 : 2.4))
                    .rotationEffect(.degrees(landed ? -9 : (reduceMotion ? -9 : -22)))
                    .opacity(landed ? 1 : 0)
                    .padding(.trailing, 18)
                    .padding(.top, max(0, notchY - 4))
                    .allowsHitTesting(false)
                    .onAppear { land() }
                    .id(stamp)
            }
        }
        .sensoryFeedback(.impact(weight: .heavy, intensity: 1), trigger: landed) { _, now in now }
    }

    private func land() {
        landed = false
        withAnimation(reduceMotion ? Motion.reduced : .spring(response: 0.3, dampingFraction: 0.6).delay(0.12)) {
            landed = true
        }
    }

    private var stampText: String? {
        switch proposal.status {
        case .completed: "SWAPPED"
        case .confirmed, .handover: "CONFIRMED"
        case .awaiting: me?.decision == .accepted ? "ACCEPTED" : nil
        default: nil
        }
    }

    // MARK: Top half

    private var details: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.m) {
                    side(label: isPast ? "You gave" : "You give", item: me?.gives, tone: .green, note: nil)
                    side(label: isPast ? "You got" : "You get", item: giver?.gives, tone: .lilac,
                         note: giver.map { "from \($0.name)" })
                }
            } else {
                HStack(alignment: .top, spacing: Space.xs) {
                    side(label: isPast ? "You gave" : "You give", item: me?.gives, tone: .green, note: nil)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 18, weight: .black))
                        .foregroundStyle(Color.swapGreen)
                        .frame(height: 46)
                        .accessibilityHidden(true)
                    side(label: isPast ? "You got" : "You get", item: giver?.gives, tone: .lilac,
                         note: giver.map { "from \($0.name)" })
                }
            }
        }
        .padding(20)
    }

    private func side(label: String, item: Item?, tone: Sticker.Tone, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Sticker(item: item, tone: tone, size: 46)
                .padding(.bottom, 4)
            Text(label)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.stone)
            Text(item?.title ?? "Item")
                .font(.rounded(16, .heavy, relativeTo: .headline))
                .foregroundStyle(Color.ink)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Color.stone)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Stub

    private var stub: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Space.s) {
                    statusSummary
                    if proposal.status == .awaiting, stampText == nil {
                        TicketCountdown(until: proposal.expiresAt)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    statusDots
                    Text(statusLine)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.ink)
                        .padding(.leading, 4)
                        .contentTransition(.numericText())
                    Spacer(minLength: 0)
                    // Once I accepted, the stamp takes this corner; the headline says who we wait on.
                    if proposal.status == .awaiting, stampText == nil {
                        TicketCountdown(until: proposal.expiresAt)
                    }
                }
                .accessibilityElement(children: .combine)
            }

            switch proposal.status {
            case .awaiting where me?.decision == .pending:
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: Space.s) {
                        Button("Decline", action: onDecline)
                            .buttonStyle(FirstRunButtonStyle(kind: .secondary))
                            .frame(maxWidth: .infinity)
                        acceptButton
                    }
                } else {
                    HStack(spacing: Space.s) {
                        Button("Decline", action: onDecline)
                            .buttonStyle(.chunkySecondary)
                            .frame(width: 118)
                        acceptButton
                    }
                }
                Text(acceptMessage)
                    .font(.footnote)
                    .foregroundStyle(Color.stone)
            case .confirmed, .handover:
                Button(action: onOpen) {
                    HStack(spacing: Space.s) {
                        Text(openTitle).fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "arrow.right").accessibilityHidden(true)
                    }
                }
                .buttonStyle(FirstRunButtonStyle())
            case .completed:
                Button("Offer your next item", action: onOpen)
                    .buttonStyle(FirstRunButtonStyle(kind: .secondary))
            default:
                EmptyView()
            }
        }
        .padding(20)
    }

    private var statusDots: some View {
        HStack(spacing: 6) {
                ForEach(stations) { s in
                    Circle()
                        .fill(dotFill(s.decision))
                        .overlay(Circle().strokeBorder(Color.ink, lineWidth: 2))
                        .frame(width: 14, height: 14)
                }
        }
        .accessibilityHidden(true)
    }

    private var statusSummary: some View {
        HStack(spacing: Space.s) {
            Text(statusLine)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.ink)
                .contentTransition(.numericText())
            Spacer(minLength: 0)
            statusDots
        }
        .accessibilityElement(children: .combine)
    }

    private var acceptButton: some View {
        Button(action: onAccept) {
            HStack(spacing: Space.s) {
                Text(acceptTitle).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "checkmark").accessibilityHidden(true)
            }
        }
        .buttonStyle(FirstRunButtonStyle())
    }

    private var statusLine: String {
        // Short when stamped, so the stamp has the right side of the stub to itself.
        if stampText != nil { return proposal.status == .awaiting ? "\(proposal.acceptedCount) of \(proposal.size) in" : "All in" }
        return switch proposal.status {
        case .completed: "Everyone swapped"
        case .confirmed, .handover: "Everyone accepted"
        default: me?.decision == .pending ? "Your turn" : "\(proposal.acceptedCount) of \(proposal.size) accepted"
        }
    }

    private func dotFill(_ d: Decision?) -> Color {
        if proposal.status == .completed { return .swapGreen }
        switch d {
        case .accepted: return .swapGreen
        case .declined: return .clay
        default: return .card
        }
    }
}

/// Ticket outline with a semicircle notch cut into each side at the tear line.
struct TicketShape: Shape {
    var notchY: CGFloat
    var notch: CGFloat = 13
    var radius: CGFloat = 26

    func path(in rect: CGRect) -> Path {
        let y = min(max(notchY, radius + notch), rect.maxY - radius - notch)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
        p.addLine(to: CGPoint(x: rect.maxX, y: y - notch))
        p.addArc(center: CGPoint(x: rect.maxX, y: y), radius: notch, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
        p.addLine(to: CGPoint(x: rect.minX, y: y + notch))
        p.addArc(center: CGPoint(x: rect.minX, y: y), radius: notch, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: radius)
        p.closeSubpath()
        return p
    }
}

private struct Perforation: View {
    var body: some View {
        Line()
            .stroke(Color.stone.opacity(0.7), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.5, 8]))
            .frame(height: 3)
            .accessibilityHidden(true)
    }
    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: rect.minX, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
        }
    }
}

/// Time left to decide, ticking each second.
private struct TicketCountdown: View {
    let until: Date
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, Int(until.timeIntervalSince(context.date)))
            let hours = left / 3600
            let days = hours / 24
            let display = days > 0
                ? "\(days) \(days == 1 ? "day" : "days") \(hours % 24) h"
                : "\(hours) h \((left % 3600) / 60) min"
            Text(display)
                .font(.rounded(14, .heavy, relativeTo: .caption))
                .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.boneDeep, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityLabel("Expires in \(days > 0 ? "\(days) \(days == 1 ? "day" : "days") and \(hours % 24) hours" : "\(hours) hours and \((left % 3600) / 60) minutes")")
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil, alignment: .leading)
        }
    }
}

/// Rubber stamp: heavy rounded caps in a thick green frame, set at an angle.
struct StampView: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 24, weight: .black, design: .rounded))
            .tracking(1.5)
            .foregroundStyle(Color.swapGreen)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.swapGreen, lineWidth: 3.5))
            .background(Color.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityLabel(text.capitalized)
    }
}

/// A short burst of flat green and lilac squares and circles. Nothing under Reduce Motion.
struct ShapeBurst: View {
    var trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fired = false

    var body: some View {
        ZStack {
            ForEach(0..<16, id: \.self) { i in
                let angle = Double(i) / 16 * 2 * .pi + Double(i % 3) * 0.21
                let distance = 90 + Double((i * 37) % 70)
                Group {
                    if i % 2 == 0 {
                        RoundedRectangle(cornerRadius: 2.5).fill(i % 4 == 0 ? Color.swapGreen : Color.lilac)
                    } else {
                        Circle().fill(i % 3 == 0 ? Color.lilac : Color.swapGreen)
                    }
                }
                .frame(width: 9 + CGFloat(i % 3) * 3, height: 9 + CGFloat(i % 3) * 3)
                .rotationEffect(.degrees(fired ? Double(i * 47 % 180) : 0))
                .offset(x: fired ? cos(angle) * distance : 0, y: fired ? sin(angle) * distance + 30 : 0)
                .scaleEffect(fired ? 0.6 : 1)
                .opacity(fired ? 0 : (reduceMotion ? 0 : 1))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger, initial: true) {
            guard !reduceMotion, trigger > 0 else { return }
            fired = false
            withAnimation(.timingCurve(0.15, 0.85, 0.35, 1, duration: 0.95)) { fired = true }
        }
    }
}
