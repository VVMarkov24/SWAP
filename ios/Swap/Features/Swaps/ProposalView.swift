import SwiftUI
import SwapCore

/// An awaiting proposal: the ring, exact items, live decisions, accept / decline the whole offer.
struct ProposalView: View {
    let proposalID: UUID
    var usedFallback = false
    @Environment(SwapStore.self) private var store
    @Environment(SwapIntelligence.self) private var ai
    @State private var explanation: String?
    @State private var confirmDecline = false
    @State private var declineTrigger = 0

    private var proposal: Proposal? { store.proposals.first { $0.id == proposalID } }

    var body: some View {
        if let p = proposal, let me = store.me {
            let ring = store.ring(for: p)
            let myDecision = p.decisions[me.id] ?? .pending
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    header(p)

                    CycleRing(nodes: ring.nodes, tokens: ring.tokens,
                              centerValue: "\(p.size)", centerCaption: "people",
                              accessibilitySummary: ring.summary)
                        .frame(maxWidth: 360)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Space.xs)

                    if let line = explanation ?? Optional(ai.templateExplanation(of: p, for: me.id, items: store.items, participants: store.participants)) {
                        Text(line)
                            .font(.body)
                            .foregroundStyle(Color.ink.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                    }

                    if usedFallback {
                        Label("Large community: best match found quickly, may not be optimal.", systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(Color.stone)
                    }

                    GiveGetCard(proposal: p)

                    DecisionsCard(proposal: p)

                    Text("Accepting commits you to this whole loop. Don't hand anything over until everyone has accepted.")
                        .font(.footnote)
                        .foregroundStyle(Color.stone)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.xl)
            }
            .safeAreaBar(edge: .bottom) {
                actionBar(p, myDecision: myDecision)
            }
            .sensoryFeedback(.warning, trigger: declineTrigger)
            .task(id: p.id) {
                let line = await ai.explain(p, for: me.id, items: store.items, participants: store.participants)
                withMotion(Motion.smooth) { explanation = line }
            }
            .confirmationDialog("Decline this swap?", isPresented: $confirmDecline, titleVisibility: .visible) {
                Button("Decline swap", role: .destructive) {
                    declineTrigger += 1
                    withMotion(Motion.smooth) { store.decline(p.id) }
                }
                Button("Keep deciding", role: .cancel) {}
            } message: {
                Text("Nobody in this loop will trade, and your item stays yours. You can look for another swap afterwards.")
            }
        }
    }

    private func header(_ p: Proposal) -> some View {
        HStack(alignment: .center) {
            StatusPill(text: "Awaiting everyone", tint: .emerald, pulsing: true)
            Spacer()
            Countdown(until: p.expiresAt)
        }
        .padding(.top, Space.xs)
    }

    @ViewBuilder
    private func actionBar(_ p: Proposal, myDecision: Decision) -> some View {
        Group {
            if myDecision == .pending {
                GlassEffectContainer(spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        Button { confirmDecline = true } label: { ActionLabel(title: "Decline") }
                            .destructiveAction()
                            .frame(maxWidth: 130)
                        Button {
                            withMotion(Motion.bouncy) { store.accept(p.id) }
                            // An overdue offer expires instead of accepting; only confirm success when it took.
                            if store.proposals.first(where: { $0.id == p.id })?.decisions[store.me?.id ?? UUID()] == .accepted {
                                Haptics.success()
                            }
                        } label: { ActionLabel(title: "Accept swap", symbol: "checkmark") }
                            .primaryAction()
                    }
                }
            } else {
                let waiting = p.decisions.values.filter { $0 == .pending }.count
                HStack(spacing: Space.s) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.onAccent, Color.jade)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("You accepted")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.ink)
                        Text(waiting == 0 ? "Confirming…" : "Waiting for \(waiting) \(waiting == 1 ? "person" : "people")")
                            .font(.footnote)
                            .foregroundStyle(Color.stone)
                            .contentTransition(.numericText())
                    }
                    Spacer()
                }
                .padding(.horizontal, Space.m)
                .frame(minHeight: 60)
                .glassEffect(.regular, in: .capsule)
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.bottom, Space.s)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .actionBarBacking()
        .motion(Motion.bouncy, value: myDecision)
    }
}

/// Time left before an unanswered proposal expires.
struct Countdown: View {
    let until: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, Int(until.timeIntervalSince(context.date).rounded(.down)))
            HStack(spacing: 5) {
                Image(systemName: "timer")
                    .foregroundStyle(left < 60 ? Color.clay : Color.emerald)
                Text(String(format: "%d:%02d", left / 60, left % 60))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.ink)
                    .contentTransition(.numericText(countsDown: true))
                    .motion(Motion.snappy, value: left)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Expires in \(left / 60) minutes \(left % 60) seconds")
        }
    }
}

/// Exactly what you give and what you get, with condition and handover facts.
struct GiveGetCard: View {
    let proposal: Proposal
    @Environment(SwapStore.self) private var store

    var body: some View {
        if let me = store.me,
           let give = proposal.leg(givenBy: me.id), let get = proposal.leg(receivedBy: me.id),
           let giveItem = store.item(give.item), let getItem = store.item(get.item) {
            GlassCard(padding: Space.m) {
                VStack(alignment: .leading, spacing: Space.m) {
                    side(title: "You give", item: giveItem, person: store.participant(give.receiver), preposition: "to")
                    HStack {
                        Rectangle().fill(Color.hairline).frame(height: 1)
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.emerald)
                            .accessibilityHidden(true)
                        Rectangle().fill(Color.hairline).frame(height: 1)
                    }
                    side(title: "You get", item: getItem, person: store.participant(get.giver), preposition: "from")
                    if !getItem.defects.isEmpty {
                        Label(getItem.defects, systemImage: "exclamationmark.magnifyingglass")
                            .font(.footnote)
                            .foregroundStyle(Color.stone)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !proposal.meetingSpot.isEmpty {
                        Label("Suggested handover: \(proposal.meetingSpot)", systemImage: "mappin.and.ellipse")
                            .font(.footnote)
                            .foregroundStyle(Color.stone)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func side(title: String, item: Item, person: Participant?, preposition: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Eyebrow(text: title, tint: title == "You get" ? .emerald : .stone)
                Spacer()
                HStack(spacing: 4) {
                    Text("\(preposition) \(person?.name.components(separatedBy: " ").first ?? "someone")")
                    if person?.isTestParticipant == true {
                        Text("· Test participant").foregroundStyle(Color.stone)
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.ink)
            }
            ItemRow(item: item, caption: "\(item.condition.title) · \(item.category.title)", thumb: 64)
        }
    }
}

/// Live per-person decisions.
struct DecisionsCard: View {
    let proposal: Proposal
    @Environment(SwapStore.self) private var store

    var body: some View {
        if let me = store.me {
            let order = store.cycleOrder(proposal, startingAt: me.id)
            GlassCard(padding: Space.m) {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack {
                        Eyebrow(text: "Decisions")
                        Spacer()
                        Text("\(proposal.acceptedCount) of \(proposal.size) accepted")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.ink)
                            .contentTransition(.numericText())
                    }
                    ForEach(order, id: \.self) { id in
                        let person = store.participant(id)
                        let decision = proposal.decisions[id] ?? .pending
                        HStack(spacing: Space.s) {
                            Avatar(participant: person, isMe: id == me.id, size: 36)
                            PersonName(participant: id == me.id ? Participant(id: me.id, name: "You", community: "") : person,
                                       font: .subheadline.weight(.semibold))
                            Spacer()
                            DecisionLabel(decision: decision)
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                    }
                    if order.contains(where: { store.participant($0)?.isTestParticipant == true }) {
                        Text("Test participants' answers are simulated on this device.")
                            .font(.caption)
                            .foregroundStyle(Color.stone)
                            .padding(.top, 2)
                    }
                }
            }
            .motion(Motion.smooth, value: proposal.decisions)
        }
    }
}

struct DecisionLabel: View {
    let decision: Decision
    var body: some View {
        HStack(spacing: 5) {
            switch decision {
            case .accepted:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.onAccent, Color.jade)
                Text("Accepted").foregroundStyle(Color.ink)
            case .declined:
                Image(systemName: "xmark.circle.fill").foregroundStyle(Color.white, Color.clay)
                Text("Declined").foregroundStyle(Color.clay)
            case .pending:
                ProgressView().controlSize(.mini).tint(Color.stone)
                Text("Deciding").foregroundStyle(Color.stone)
            }
        }
        .font(.footnote.weight(.semibold))
        .transition(.scale(scale: 0.8).combined(with: .opacity))
        .id(decision)
    }
}
