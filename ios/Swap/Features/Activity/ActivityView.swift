import SwiftUI
import SwapCore

/// Timeline of my proposals and outcomes, plus an honest impact line.
struct ActivityView: View {
    @Environment(SwapStore.self) private var store
    @Environment(Router.self) private var router

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    impact

                    if store.myProposals.isEmpty {
                        EmptyState(symbol: "clock", title: "Nothing here yet",
                                   message: "Your proposals, confirmed swaps and outcomes will appear here.") {
                            Button { router.showActivity = false; router.tab = .swaps } label: { ActionLabel(title: "Go to Swaps") }
                                .secondaryAction()
                        }
                        .padding(.top, Space.xl)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Eyebrow(text: "Your swaps")
                                .padding(.bottom, Space.s)
                            ForEach(Array(store.myProposals.enumerated()), id: \.element.id) { index, p in
                                TimelineRow(proposal: p, isLast: index == store.myProposals.count - 1)
                            }
                        }
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.xxl)
            }
            .navigationTitle("Activity")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ProfileButton() } }
            .glowBackground()
        }
    }

    private var impactNote: String {
        let sim = store.recirculatedBySimulated
        let lead = sim > 0 ? "Including \(sim) from simulated test participants. " : ""
        return lead + "Counted from completed swaps on this device. We don't estimate CO₂ or money saved."
    }

    private var impact: some View {
        GlassCard(padding: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("\(store.recirculatedItemCount)")
                    .font(.system(size: 56, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.ink)
                    .contentTransition(.numericText())
                Text("\(store.recirculatedItemCount == 1 ? "item" : "items") recirculated in \(store.community)")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.ink)
                Text(impactNote)
                    .font(.footnote)
                    .foregroundStyle(Color.stone)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(.top, Space.xs)
        .accessibilityElement(children: .combine)
    }
}

private struct TimelineRow: View {
    let proposal: Proposal
    let isLast: Bool
    @Environment(SwapStore.self) private var store
    @Environment(Router.self) private var router

    var body: some View {
        let me = store.me?.id ?? UUID()
        let gave = proposal.leg(givenBy: me).flatMap { store.item($0.item) }
        let got = proposal.leg(receivedBy: me).flatMap { store.item($0.item) }
        HStack(alignment: .top, spacing: Space.m) {
            VStack(spacing: 0) {
                Image(systemName: proposal.status.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(proposal.status.tint)
                    .frame(width: 36, height: 36)
                    .background(Color.boneDeep, in: .circle)
                    .overlay(Circle().strokeBorder(Color.ink, lineWidth: 1.5))
                if !isLast {
                    Rectangle().fill(Color.hairline).frame(width: 1.5).frame(maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(proposal.status.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.ink)
                    Spacer()
                    Text(proposal.createdAt, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(Color.stone)
                }
                Text("\(proposal.size)-person loop")
                    .font(.footnote)
                    .foregroundStyle(Color.stone)
                if let gave, let got {
                    Text("Give \(gave.title) · get \(got.title)")
                        .font(.footnote)
                        .foregroundStyle(Color.ink.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if proposal.isLive {
                    Button("Open") { router.tab = .swaps }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.emerald)
                        .frame(minHeight: 32)
                }
            }
            .padding(.bottom, Space.l)
        }
        .accessibilityElement(children: .combine)
    }
}
