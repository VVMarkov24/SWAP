import SwiftUI
import SwapCore

/// Confirmed loop: who you give to, who you get from, where, and the code check.
struct HandoverView: View {
    let proposalID: UUID
    @Environment(SwapStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rotation: Double = 0
    @State private var showReport = false
    @State private var confirmCancel = false

    private var proposal: Proposal? { store.proposals.first { $0.id == proposalID } }

    var body: some View {
        if let p = proposal, let me = store.me,
           let give = p.leg(givenBy: me.id), let get = p.leg(receivedBy: me.id) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    VStack(alignment: .leading, spacing: Space.m) {
                        LogoMark(size: 64, rotation: rotation)
                        Text("Everyone said yes")
                            .font(.serif(.largeTitle))
                            .foregroundStyle(Color.ink)
                        Text(p.status == .confirmed
                             ? "All \(p.size) people accepted. Your items are reserved for this loop. Handover details are opening."
                             : "Meet, check the item, then confirm with the code. Mark it received only after it is in your hands.")
                            .font(.body)
                            .foregroundStyle(Color.stone)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, Space.xs)

                    progress(p)

                    GiveCard(proposal: p, leg: give)
                    GetCard(proposal: p, leg: get)

                    if !p.meetingSpot.isEmpty {
                        GlassCard(padding: Space.m) {
                            HStack(spacing: Space.s) {
                                Image(systemName: "mappin.and.ellipse")
                                    .font(.title3)
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(Color.emerald)
                                    .frame(width: 44, height: 44)
                                    .background(Color.boneDeep, in: .circle)
                    .overlay(Circle().strokeBorder(Color.ink, lineWidth: 1.5))
                                VStack(alignment: .leading, spacing: 2) {
                                    Eyebrow(text: "Meet at")
                                    Text(p.meetingSpot)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(Color.ink)
                                    Text("Somewhere public, in daylight. Inspect before you confirm.")
                                        .font(.footnote)
                                        .foregroundStyle(Color.stone)
                                }
                            }
                        }
                    }

                    VStack(spacing: Space.s) {
                        Button { showReport = true } label: {
                            ActionLabel(title: "Report a problem", symbol: "exclamationmark.bubble")
                        }
                        .destructiveAction()
                        if p.status == .confirmed {
                            Button("Can't make it? Cancel this swap") { confirmCancel = true }
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.clay)
                                .frame(minHeight: 44)
                        }
                    }
                    .padding(.top, Space.xs)
                }
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.xxl)
            }
            .task(id: p.id) {
                Haptics.success()
                guard !reduceMotion else { return }
                try? await Task.sleep(for: .milliseconds(250))
                withAnimation(Motion.spin) { rotation += 360 }
            }
            .sheet(isPresented: $showReport) {
                ReportProblemSheet(proposalID: p.id)
            }
            .confirmationDialog("Cancel this swap?", isPresented: $confirmCancel, titleVisibility: .visible) {
                Button("Cancel swap", role: .destructive) { store.decline(p.id) }
                Button("Keep it", role: .cancel) {}
            } message: {
                Text("Everyone in the loop keeps their own item. Nothing has been handed over yet.")
            }
        }
    }

    private func progress(_ p: Proposal) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack {
                Text(p.status == .confirmed ? "Confirmed" : "Handover")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink)
                Spacer()
                Text("\(p.receivedCount) of \(p.size) received")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.stone)
                    .contentTransition(.numericText())
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.hairline)
                    Capsule().fill(Color.jade)
                        .frame(width: geo.size.width * CGFloat(p.receivedCount) / CGFloat(max(p.size, 1)))
                        .opacity(p.receivedCount == 0 ? 0 : 1)
                }
            }
            .frame(height: 6)
            .motion(Motion.smooth, value: p.receivedCount)
            if p.participantIDs.contains(where: { store.participant($0)?.isTestParticipant == true }) {
                Text("Test participants' confirmations are simulated.")
                    .font(.caption)
                    .foregroundStyle(Color.stone)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct GiveCard: View {
    let proposal: Proposal
    let leg: Leg
    @Environment(SwapStore.self) private var store

    var body: some View {
        let receiver = store.participant(leg.receiver)
        let item = store.item(leg.item)
        let done = proposal.received[leg.receiver] == true
        GlassCard(padding: Space.m) {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.s) {
                    Avatar(participant: receiver, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Eyebrow(text: "Give to")
                        PersonName(participant: receiver)
                    }
                    Spacer()
                    if done {
                        DecisionLabel(decision: .accepted).hidden().overlay {
                            Label("Received", systemImage: "checkmark.circle.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.jade)
                        }
                    }
                }
                if let item {
                    Text("Your \(item.title)")
                        .font(.subheadline)
                        .foregroundStyle(Color.stone)
                }
                if proposal.status == .handover, let code = proposal.codeToShare(givenBy: leg.giver) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Read them this code when you hand it over")
                            .font(.footnote)
                            .foregroundStyle(Color.stone)
                        CodeBoxes(code: code, filled: true)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Your handover code: \(code.map(String.init).joined(separator: " "))")
                    }
                } else if proposal.status == .confirmed {
                    Text("Your code appears when handover opens.")
                        .font(.footnote)
                        .foregroundStyle(Color.stone)
                }
            }
        }
        .motion(Motion.smooth, value: done)
    }
}

private struct GetCard: View {
    let proposal: Proposal
    let leg: Leg
    @Environment(SwapStore.self) private var store
    @State private var code = ""
    @State private var wrong = 0
    @State private var error: String?
    @State private var showGiverScreen = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let giver = store.participant(leg.giver)
        let item = store.item(leg.item)
        let done = proposal.received[leg.receiver] == true
        GlassCard(padding: Space.m) {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.s) {
                    Avatar(participant: giver, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Eyebrow(text: "Get from", tint: .emerald)
                        PersonName(participant: giver)
                    }
                    Spacer()
                }
                if let item {
                    ItemRow(item: item, thumb: 52)
                }

                if done {
                    Label("You confirmed you received it", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.jade)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                } else if proposal.status == .handover && proposal.isCodeLocked(for: leg.receiver) {
                    Label("Too many wrong codes, so code entry is locked for this swap. If the handover went wrong, report a problem below.",
                          systemImage: "lock.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.clay)
                        .fixedSize(horizontal: false, vertical: true)
                } else if proposal.status == .handover {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text("Enter the code \(giver?.name.components(separatedBy: " ").first ?? "they") reads to you")
                            .font(.footnote)
                            .foregroundStyle(Color.stone)
                        ZStack {
                            TextField("", text: $code)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                                .focused($focused)
                                .foregroundStyle(.clear)
                                .tint(.clear)
                                .accessibilityLabel("Handover code, four digits")
                                .onChange(of: code) { _, new in
                                    let digits = String(new.filter(\.isNumber).prefix(4))
                                    if digits != new { code = digits }
                                    if !new.isEmpty { error = nil }
                                }
                            CodeBoxes(code: code, filled: false, focused: focused)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                        .contentShape(.rect)
                        .onTapGesture { focused = true }
                        .modifier(Shake(trigger: reduceMotion ? 0 : wrong))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.45), value: wrong)

                        if let error {
                            Text(error)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Color.clay)
                                .transition(.opacity)
                        }

                        Button {
                            submit()
                        } label: { ActionLabel(title: "Confirm received", symbol: "checkmark") }
                            .primaryAction()
                            .disabled(code.count < 4)

                        if giver?.isTestParticipant == true {
                            Button {
                                showGiverScreen = true
                            } label: {
                                Label("Open \(giver?.name.components(separatedBy: " ").first ?? "their")'s screen (simulated)", systemImage: "iphone.gen3")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(Color.emerald)
                                    .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .motion(Motion.smooth, value: done)
        .motion(Motion.smooth, value: error)
        .sensoryFeedback(.error, trigger: wrong)
        .sheet(isPresented: $showGiverScreen) {
            SimulatedGiverScreen(proposal: proposal, giver: giver, receiverName: store.me?.name ?? "you")
        }
    }

    private func submit() {
        if store.confirmReceived(proposal.id, code: code) {
            focused = false
            Haptics.success()
        } else {
            wrong += 1
            code = ""
            let left = store.proposals.first { $0.id == proposal.id }?.remainingCodeAttempts(for: leg.receiver) ?? 0
            error = left > 0
                ? "That code doesn't match. \(left) \(left == 1 ? "try" : "tries") left."
                : nil
        }
    }
}

/// Four big digit boxes.
struct CodeBoxes: View {
    let code: String
    var filled: Bool
    var focused: Bool = false

    var body: some View {
        HStack(spacing: Space.xs) {
            ForEach(0..<4, id: \.self) { i in
                let ch = i < code.count ? String(code[code.index(code.startIndex, offsetBy: i)]) : ""
                Text(ch.isEmpty ? " " : ch)
                    .font(.system(.title, design: .monospaced).weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 60)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(filled ? Color.brandMint.opacity(0.28) : Color.paper.opacity(0.7))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(!filled && focused && i == code.count ? Color.emerald : Color.hairline,
                                          lineWidth: !filled && focused && i == code.count ? 2 : 1)
                    )
                    .contentTransition(.numericText())
                    .motion(Motion.snappy, value: code)
            }
        }
    }
}

/// Horizontal shake for a wrong code. Settles at zero on every integer trigger.
struct Shake: GeometryEffect {
    var animatableData: CGFloat

    init(trigger: Int) { animatableData = CGFloat(trigger) }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 9 * sin(animatableData * .pi * 6), y: 0))
    }
}

/// Demo stand-in for a test participant's phone: what the giver would read out at the handover.
/// It shows the giver's own share code (`codeToShare(givenBy:)`), clearly labelled as simulated.
private struct SimulatedGiverScreen: View {
    let proposal: Proposal
    let giver: Participant?
    let receiverName: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let first = giver?.name.components(separatedBy: " ").first ?? "Their"
        let code = giver.flatMap { proposal.codeToShare(givenBy: $0.id) } ?? "----"
        VStack(alignment: .leading, spacing: Space.l) {
            HStack {
                Tag(text: "Simulated · Test participant", symbol: "flask", tint: .emerald)
                Spacer()
                Button(role: .close) { dismiss() }
                    .buttonStyle(.chunkySecondary)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("\(first)'s screen")
                    .font(.serif(.title))
                    .foregroundStyle(Color.ink)
                Text("In a real swap \(first) reads this aloud from their own phone when handing the item to \(receiverName). Here their phone is simulated.")
                    .font(.subheadline)
                    .foregroundStyle(Color.stone)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CodeBoxes(code: code, filled: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Simulated code \(code)")
                .accessibilityIdentifier("simulatedCode")
                .accessibilityValue(code)
            Spacer(minLength: 0)
        }
        .padding(Space.l)
        .presentationDetents([.height(340)])
    }
}

private struct ReportProblemSheet: View {
    let proposalID: UUID
    @Environment(SwapStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var reason = "The other person didn't show up"
    @State private var note = ""

    private let reasons = [
        "The other person didn't show up",
        "The item isn't as described",
        "I felt unsafe",
        "Something else",
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("What happened?", selection: $reason) {
                        ForEach(reasons, id: \.self) { Text($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("What happened?")
                }
                Section {
                    TextField("Add detail (optional)", text: $note, axis: .vertical)
                        .lineLimit(3...6)
                } footer: {
                    Text("Reporting ends this swap. Items already confirmed as received count as swapped; everything else goes back to its owner.")
                }
            }
            .scrollContentBackground(.hidden)
            .glowBackground(0.6)
            .navigationTitle("Report a problem")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Report", role: .destructive) {
                        let text = note.isEmpty ? reason : "\(reason): \(note)"
                        store.reportProblem(proposalID, reason: text)
                        Haptics.warning()
                        dismiss()
                    }
                    .tint(.clay)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
