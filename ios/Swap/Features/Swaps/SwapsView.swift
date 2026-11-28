import SwiftUI
import SwapCore

/// The heart of the app: find → proposal → confirmed → handover → completed, or an honest no-match.
struct SwapsView: View {
    @Environment(SwapStore.self) private var store
    @Environment(Router.self) private var router
    @State private var searching = false
    @State private var report: MatchReport?
    @State private var usedFallback = false
    @AppStorage("swap.dismissedOutcome") private var dismissedOutcome = ""

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle("Swaps")
                .toolbar { ToolbarItem(placement: .topBarTrailing) { ProfileButton() } }
                .glowBackground()
                .motion(Motion.smooth, value: phaseKey)
        }
        .onChange(of: store.myWants.acceptable) { report = nil }
        .onChange(of: store.myItem?.id) { report = nil }
        .onAppear {
            if router.pendingFind {
                router.pendingFind = false
                Task { await find() }
            }
        }
    }

    /// Identity of the current phase, so phase changes cross-fade.
    private var phaseKey: String {
        if let p = store.myActiveProposal { return "live-\(p.id)-\(p.status == .awaiting ? "a" : "h")" }
        if let o = outcome { return "outcome-\(o.id)" }
        if searching { return "searching" }
        if report != nil { return "nomatch" }
        return "idle-\(store.myItem == nil)-\(store.myWants.acceptable.isEmpty)"
    }

    private var outcome: Proposal? {
        guard let last = store.myProposals.first, !last.isLive, last.id.uuidString != dismissedOutcome else { return nil }
        return last
    }

    @ViewBuilder private var content: some View {
        if let p = store.myActiveProposal {
            if p.status == .awaiting {
                ProposalView(proposalID: p.id, usedFallback: usedFallback)
                    .transition(.opacity)
            } else {
                HandoverView(proposalID: p.id)
                    .transition(.opacity)
            }
        } else if let o = outcome {
            OutcomeView(proposal: o) {
                dismissedOutcome = o.id.uuidString
            } findAgain: {
                dismissedOutcome = o.id.uuidString
                Task { await find() }
            }
            .transition(.opacity)
        } else if store.myItem == nil {
            ScrollView {
                EmptyState(symbol: "shippingbox", title: "Offer something first",
                           message: "Every swap starts with one item of yours. Add a photo and a few honest facts.") {
                    Button { router.tab = .myItem } label: { ActionLabel(title: "Offer an item", symbol: "plus") }
                        .primaryAction()
                }
                .padding(.top, 80)
            }
        } else if store.myWants.acceptable.isEmpty {
            ScrollView {
                EmptyState(symbol: "heart", title: "Pick what you'd take",
                           message: "swap only proposes items you have said you'd genuinely accept. Pick at least one.") {
                    Button { router.tab = .wants } label: { ActionLabel(title: "Choose your wants", symbol: "heart") }
                        .primaryAction()
                    Button { router.tab = .wants } label: { ActionLabel(title: "Choose items in Wants") }
                        .secondaryAction()
                }
                .padding(.top, 80)
            }
        } else if searching {
            SearchingView()
                .transition(.opacity)
        } else if let report {
            NoMatchView(report: report) {
                Task { await find() }
            }
            .transition(.opacity)
        } else {
            ReadyView { Task { await find() } }
                .transition(.opacity)
        }
    }

    private func find() async {
        guard !searching else { return }
        withMotion(Motion.smooth) { searching = true; report = nil }
        // The engine is instant; a short beat lets the mark read as "working" without stalling.
        try? await Task.sleep(for: .milliseconds(1100))
        let result = store.findSwaps()
        withMotion(Motion.smooth) {
            searching = false
            usedFallback = result.usedFallback
            if store.myActiveProposal == nil { report = result }
        }
        if store.myActiveProposal != nil { Haptics.success() } else { Haptics.tap(.light) }
    }
}

// MARK: - Ready

private struct ReadyView: View {
    @Environment(SwapStore.self) private var store
    let onFind: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: Space.xl) {
                VStack(spacing: Space.l) {
                    LogoMark(size: 112)
                    VStack(spacing: Space.xs) {
                        Text("Ready when you are")
                            .font(.serif(.largeTitle))
                            .foregroundStyle(Color.ink)
                            .multilineTextAlignment(.center)
                        Text("swap looks for a loop where everyone gets something they picked. Nothing moves until all of them accept.")
                            .font(.body)
                            .foregroundStyle(Color.stone)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.top, Space.xl)

                if let item = store.myItem {
                    GlassCard(padding: Space.m) {
                        VStack(alignment: .leading, spacing: Space.m) {
                            Eyebrow(text: "You offer")
                            ItemRow(item: item)
                            Divider().overlay(Color.hairline)
                            HStack {
                                Eyebrow(text: "You'd take")
                                Spacer()
                                Text("\(store.myWants.acceptable.count) \(store.myWants.acceptable.count == 1 ? "item" : "items")")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.ink)
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                VStack(spacing: Space.s) {
                    Button(action: onFind) { ActionLabel(title: "Find my swap", symbol: "arrow.triangle.2.circlepath") }
                        .primaryAction()
                    Text("Loops include up to \(SwapStore.maxCycleLength) people.")
                        .font(.footnote)
                        .foregroundStyle(Color.stone)
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.bottom, Space.xxl)
        }
    }
}

// MARK: - Searching

private struct SearchingView: View {
    @Environment(SwapStore.self) private var store
    var body: some View {
        VStack(spacing: Space.l) {
            WorkingLogo(size: 132, isWorking: true)
            VStack(spacing: Space.xs) {
                Text("Looking for a loop")
                    .font(.serif(.title))
                    .foregroundStyle(Color.ink)
                Text("Checking every offer and pick in \(store.community)")
                    .font(.subheadline)
                    .foregroundStyle(Color.stone)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, Space.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .offset(y: -40)
        .accessibilityElement(children: .combine)
    }
}
