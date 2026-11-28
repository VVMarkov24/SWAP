import SwiftUI
import SwapCore

/// Honest no-match: say so, keep the item listed, and offer real picks that could open a loop.
struct NoMatchView: View {
    let report: MatchReport
    let onRetry: () -> Void
    @Environment(SwapStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(SwapIntelligence.self) private var ai
    @State private var result: UnblockerResult?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.m) {
                    LogoMark(size: 56)
                        .opacity(0.55)
                        .saturation(0.4)
                    Text("No loop yet")
                        .font(.serif(.largeTitle))
                        .foregroundStyle(Color.ink)
                    Text("Nobody who has something you picked wants your \(store.myItem?.title ?? "item") right now, so there's no honest swap to propose. Your item stays listed and yours.")
                        .font(.body)
                        .foregroundStyle(Color.stone)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, Space.xs)

                stats

                if report.usedFallback {
                    Label("Large community: best match found quickly, may not be optimal.", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(Color.stone)
                }

                unblockers

                VStack(spacing: Space.s) {
                    Button(action: onRetry) { ActionLabel(title: "Search again", symbol: "arrow.clockwise") }
                        .primaryAction()
                    Button { router.tab = .wants } label: { ActionLabel(title: "Adjust my wants") }
                        .secondaryAction()
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.bottom, Space.xxl)
        }
        .task {
            guard let me = store.me else { return }
            let r = await ai.unblockers(me: me.id, items: store.items, wants: store.wants,
                                        proposals: store.proposals, participants: store.participants,
                                        includeTestParticipants: store.simulateTestParticipants,
                                        maxCycleLength: report.maxCycleLength, limit: 3)
            withMotion(Motion.smooth) { result = r }
        }
    }

    private var stats: some View {
        let me = store.me?.id
        let total = report.matched.union(report.unmatched).subtracting(me.map { [$0] } ?? []).count
        return HStack(spacing: Space.m) {
            stat("\(total)", "others checked")
            Divider().frame(height: 36).overlay(Color.hairline)
            stat("\(report.matched.count)", "in a loop now")
            Divider().frame(height: 36).overlay(Color.hairline)
            stat("\(report.maxCycleLength)", "max loop size")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.m)
        .glassCard(radius: 22)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.serif(.title2))
                .foregroundStyle(Color.ink)
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(Color.stone)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var unblockers: some View {
        if let result {
            if result.picks.isEmpty {
                if let note = result.note {
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(Color.stone)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: Space.s) {
                    Eyebrow(text: "Would open a loop")
                    Text("If you'd genuinely take one of these, adding it could complete a swap. Only add what you'd really accept.")
                        .font(.footnote)
                        .foregroundStyle(Color.stone)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(result.picks) { pick in
                        if let item = store.item(pick.itemID) {
                            UnblockerRow(item: item, pick: pick) {
                                withMotion(Motion.bouncy) { store.setAcceptable(item.id, true) }
                                Haptics.selection()
                                onRetry()
                            }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        } else {
            HStack(spacing: Space.s) {
                ProgressView()
                Text("Looking for picks that would open a loop…")
                    .font(.subheadline)
                    .foregroundStyle(Color.stone)
            }
        }
    }
}

private struct UnblockerRow: View {
    let item: Item
    let pick: Unblocker
    let add: () -> Void
    @Environment(SwapStore.self) private var store

    var body: some View {
        GlassCard(padding: Space.m) {
            VStack(alignment: .leading, spacing: Space.s) {
                ItemRow(item: item, caption: pick.reason, thumb: 56)
                HStack(spacing: Space.s) {
                    VStack(alignment: .leading, spacing: 1) {
                        Label(pick.loopSize == 2 ? "Direct swap" : "Opens a loop of \(pick.loopSize)", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.emerald)
                        if store.participant(pick.ownerID)?.isTestParticipant == true {
                            Text("Test participant")
                                .font(.caption)
                                .foregroundStyle(Color.stone)
                        }
                    }
                    Spacer()
                    Button(action: add) {
                        Label("Add & search again", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.glassProminent)
                    .tint(.actionFill)
                    .accessibilityLabel("Add \(item.title) to your picks and search again")
                }
            }
        }
    }
}
