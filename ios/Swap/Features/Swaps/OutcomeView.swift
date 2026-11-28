import SwiftUI
import SwapCore

/// Final state of my latest proposal: completed, or why it didn't happen.
struct OutcomeView: View {
    let proposal: Proposal
    let onDone: () -> Void
    let findAgain: () -> Void
    @Environment(SwapStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rotation: Double = 0
    @State private var drawn = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if proposal.status == .completed {
                    completed
                } else {
                    ended
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.l)
            .padding(.bottom, Space.xxl)
        }
    }

    // MARK: Completed

    @ViewBuilder private var completed: some View {
        let me = store.me?.id ?? UUID()
        let gave = proposal.leg(givenBy: me).flatMap { store.item($0.item) }
        let got = proposal.leg(receivedBy: me).flatMap { store.item($0.item) }
        let to = proposal.leg(givenBy: me).flatMap { store.participant($0.receiver) }
        let from = proposal.leg(receivedBy: me).flatMap { store.participant($0.giver) }

        VStack(alignment: .leading, spacing: Space.m) {
            LogoMark(size: 96, rotation: rotation, drawn: drawn)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.m)
            Text("Swapped.")
                .font(.serif(.largeTitle))
                .foregroundStyle(Color.ink)
            Text("All \(proposal.size) people confirmed receipt with their codes. Nothing was bought or sold."
                 + (proposal.participantIDs.contains { store.participant($0)?.isTestParticipant == true }
                    ? " Test participants' confirmations are simulated." : ""))
                .font(.body)
                .foregroundStyle(Color.stone)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task {
            if reduceMotion { drawn = true; return }
            drawn = false
            try? await Task.sleep(for: .milliseconds(150))
            drawn = true
            try? await Task.sleep(for: .milliseconds(900))
            withAnimation(Motion.spin) { rotation += 360 }
            Haptics.success()
        }

        if let got {
            GlassCard(padding: Space.m, tint: Color.brandMint.opacity(0.18)) {
                VStack(alignment: .leading, spacing: Space.s) {
                    Eyebrow(text: "You got", tint: .emerald)
                    ItemRow(item: got, caption: "From \(from?.name ?? "someone")\(from?.isTestParticipant == true ? " · Test participant" : "")", thumb: 72)
                }
            }
        }
        if let gave {
            GlassCard(padding: Space.m) {
                VStack(alignment: .leading, spacing: Space.s) {
                    Eyebrow(text: "You gave")
                    ItemRow(item: gave, caption: "To \(to?.name ?? "someone")\(to?.isTestParticipant == true ? " · Test participant" : "")", thumb: 56)
                }
            }
        }

        VStack(spacing: Space.s) {
            Button {
                onDone()
                router.tab = .myItem
            } label: { ActionLabel(title: "Offer something new", symbol: "plus") }
                .primaryAction()
            Button(action: onDone) { ActionLabel(title: "Done") }
                .secondaryAction()
        }
        .padding(.top, Space.s)
    }

    // MARK: Ended without a swap

    @ViewBuilder private var ended: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Image(systemName: proposal.status.symbol)
                .font(.system(size: 34, weight: .bold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(proposal.status.tint)
                .frame(width: 72, height: 72)
                .background(Color.boneDeep, in: .circle)
                    .overlay(Circle().strokeBorder(Color.ink, lineWidth: 1.5))
            Text(headline)
                .font(.serif(.largeTitle))
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(message)
                .font(.body)
                .foregroundStyle(Color.stone)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let item = store.myItem {
            GlassCard(padding: Space.m) {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack {
                        Eyebrow(text: "Still yours")
                        Spacer()
                        StatusPill(text: item.availability.title, tint: item.availability.tint)
                    }
                    ItemRow(item: item)
                }
            }
        }

        VStack(spacing: Space.s) {
            Button(action: findAgain) { ActionLabel(title: "Find another swap", symbol: "arrow.triangle.2.circlepath") }
                .primaryAction()
                .disabled(store.myItem == nil)
            Button {
                onDone()
                router.tab = .wants
            } label: { ActionLabel(title: "Adjust my wants") }
                .secondaryAction()
        }
        .padding(.top, Space.s)
    }

    private var headline: String {
        switch proposal.status {
        case .declined(let by):
            by == store.me?.id ? "You declined"
                : store.participant(by)?.isTestParticipant == true ? "\(firstName(by)) (test participant) declined"
                : "\(firstName(by)) declined"
        case .expired: "This offer expired"
        case .canceled: "Swap canceled"
        case .disputed: "Problem reported"
        default: proposal.status.title
        }
    }

    private var message: String {
        switch proposal.status {
        case .declined(let by):
            let tag = store.participant(by)?.isTestParticipant == true ? "'s simulated answer" : ""
            return by == store.me?.id
                ? "Nobody in that loop traded. Your item stays yours and listed. swap won't propose the same loop again."
                : "\(firstName(by))\(tag) was no, so nobody in the loop trades. Your item stays yours and listed."
        case .expired:
            return "Not everyone answered in time, so nothing moved. Your item is available again."
        case .canceled(let reason):
            let r = reason.trimmingCharacters(in: .whitespaces)
            return (r.hasSuffix(".") ? r : r + ".") + " Everyone keeps their own item."
        case .disputed(let reason):
            return "“\(reason)” Items already confirmed as received count as swapped. Everything else went back to its owner."
        default:
            return ""
        }
    }

    private func firstName(_ id: UUID) -> String {
        store.participant(id)?.name.components(separatedBy: " ").first ?? "Someone"
    }
}
