import SwiftUI
import SwapCore

/// Soft press: scale and dim with a snappy spring.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .motion(Motion.snappy, value: configuration.isPressed)
    }
}

/// Toolbar avatar that opens Profile.
struct ProfileButton: View {
    @Environment(SwapStore.self) private var store
    @Environment(Router.self) private var router

    var body: some View {
        Button { router.showProfile = true } label: {
            Text(initial)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.emerald)
                .frame(width: 32, height: 32)
        }
        .accessibilityLabel("Profile and settings")
    }

    private var initial: String {
        String(store.me?.name.first ?? "S").uppercased()
    }
}

/// A person's avatar: glass circle with their symbol.
struct Avatar: View {
    let participant: Participant?
    var isMe: Bool = false
    var size: CGFloat = 40

    var body: some View {
        Group {
            if isMe {
                Text("You")
                    .font(.system(size: size * 0.3, weight: .bold))
                    .foregroundStyle(Color.onAccentInk)
            } else {
                Image(systemName: participant?.avatarSymbol ?? "person.fill")
                    .font(.system(size: size * 0.42, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.emerald)
            }
        }
        .frame(width: size, height: size)
        .background(isMe ? Color.swapGreen : Color.boneDeep, in: .circle)
        .overlay(Circle().strokeBorder(Color.ink, lineWidth: 1.5))
        .accessibilityHidden(true)
    }
}

/// Name with the mandatory "Test participant" label for seeded people.
struct PersonName: View {
    let participant: Participant?
    var font: Font = .body.weight(.semibold)

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(participant?.name ?? "Someone")
                .font(font)
                .foregroundStyle(Color.ink)
            if participant?.isTestParticipant == true {
                Tag(text: "Test participant", symbol: "flask")
            }
        }
    }
}

/// Uppercase eyebrow over a section.
struct Eyebrow: View {
    let text: String
    var tint: Color = .stone
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .tracking(1.1)
            .textCase(.uppercase)
            .foregroundStyle(tint)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Label / value line in a facts card.
struct FactRow: View {
    let label: String
    let value: String
    var symbol: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            if let symbol {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.emerald)
                    .frame(width: 22)
            }
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Color.stone)
            Spacer(minLength: Space.s)
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.ink)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// Empty / error state: mark or symbol, serif title, one line, actions.
struct EmptyState<Actions: View>: View {
    var symbol: String? = nil
    var showLogo: Bool = false
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: Space.l) {
            if showLogo {
                LogoMark(size: 88)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 40, weight: .bold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.emerald)
                    .frame(width: 96, height: 96)
                    .background(Color.boneDeep, in: .circle)
                    .overlay(Circle().strokeBorder(Color.ink, lineWidth: 1.5))
            }
            VStack(spacing: Space.xs) {
                Text(title)
                    .font(.serif(.title2))
                    .foregroundStyle(Color.ink)
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.body)
                    .foregroundStyle(Color.stone)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            VStack(spacing: Space.s) { actions }
                .frame(maxWidth: 340)
        }
        .padding(.horizontal, Space.page)
        .frame(maxWidth: .infinity)
    }
}

extension ProposalStatus {
    var title: String {
        switch self {
        case .awaiting: "Awaiting decisions"
        case .confirmed: "Confirmed"
        case .handover: "Handover"
        case .completed: "Completed"
        case .declined: "Declined"
        case .expired: "Expired"
        case .canceled: "Canceled"
        case .disputed: "Problem reported"
        }
    }

    var tint: Color {
        switch self {
        case .awaiting: .stone
        case .confirmed, .handover: .emerald
        case .completed: .jade
        case .declined, .disputed: .clay
        case .expired, .canceled: .stone
        }
    }

    var symbol: String {
        switch self {
        case .awaiting: "hourglass"
        case .confirmed: "checkmark.seal"
        case .handover: "hand.raised"
        case .completed: "checkmark.circle"
        case .declined: "xmark.circle"
        case .expired: "clock.badge.xmark"
        case .canceled: "minus.circle"
        case .disputed: "exclamationmark.bubble"
        }
    }
}

extension Availability {
    var title: String {
        switch self {
        case .available: "Available"
        case .reserved: "Reserved"
        case .swapped: "Swapped"
        case .withdrawn: "Withdrawn"
        }
    }
    var tint: Color {
        switch self {
        case .available: .jade
        case .reserved: .emerald
        case .swapped: .stone
        case .withdrawn: .stone
        }
    }
}

extension SwapStore {
    /// People of a proposal in cycle order, starting with `start` (me).
    func cycleOrder(_ proposal: Proposal, startingAt start: UUID) -> [UUID] {
        var order: [UUID] = []
        var current = start
        for _ in 0..<proposal.legs.count {
            order.append(current)
            guard let next = proposal.leg(givenBy: current)?.receiver, next != start else { break }
            current = next
        }
        return order
    }

    /// Ring model for the hero view.
    func ring(for proposal: Proposal) -> (nodes: [RingNode], tokens: [RingToken], summary: String) {
        guard let me else { return ([], [], "") }
        let order = proposal.involves(me.id) ? cycleOrder(proposal, startingAt: me.id)
                                             : cycleOrder(proposal, startingAt: proposal.legs.first?.giver ?? me.id)
        var nodes: [RingNode] = []
        var tokens: [RingToken] = []
        var lines: [String] = []
        for id in order {
            let person = participant(id)
            let state: RingNode.State = switch proposal.decisions[id] {
            case .accepted: .accepted
            case .declined: .declined
            case .pending: proposal.status == .awaiting ? .pending : .none
            case nil: .none
            }
            nodes.append(RingNode(id: id, name: person?.name.components(separatedBy: " ").first ?? "Someone",
                                  symbol: person?.avatarSymbol ?? "person.fill",
                                  isMe: id == me.id, isTest: person?.isTestParticipant ?? false,
                                  state: state))
            if let leg = proposal.leg(givenBy: id), let thing = item(leg.item) {
                tokens.append(RingToken(id: thing.id, symbol: thing.symbol, title: thing.title))
                func spoken(_ p: Participant?) -> String {
                    (p?.name ?? "someone") + (p?.isTestParticipant == true ? " (test participant)" : "")
                }
                let giver = id == me.id ? "You" : spoken(person)
                let receiver = leg.receiver == me.id ? "you" : spoken(participant(leg.receiver))
                lines.append("\(giver) give\(id == me.id ? "" : "s") \(thing.title) to \(receiver)")
            }
        }
        let summary = "Swap loop of \(order.count) people. " + lines.joined(separator: ". ")
        return (nodes, tokens, summary)
    }
}
