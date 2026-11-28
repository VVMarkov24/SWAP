import SwiftUI
import SwapCore

/// Home, "Loop Line": where my swap stands, drawn as a metro line, with the ticket to act on it.
struct HomeView: View {
    @Environment(SwapStore.self) private var store
    @Environment(Router.self) private var router
    @State private var confirmDecline = false
    @State private var burst = 0

    private enum Phase {
        case awaiting(Proposal), meet(Proposal), swapped(Proposal), none

        var proposal: Proposal? {
            switch self {
            case .awaiting(let p), .meet(let p), .swapped(let p): p
            case .none: nil
            }
        }
    }

    private var phase: Phase {
        if let p = store.myActiveProposal { return p.status == .awaiting ? .awaiting(p) : .meet(p) }
        if store.myItem == nil, let last = store.myProposals.first, last.status == .completed { return .swapped(last) }
        return .none
    }

    var body: some View {
        let phase = phase
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                topBar
                headline(phase)
                if let p = phase.proposal {
                    let stations = store.loopStations(p)
                    LoopMapCard(stations: stations, place: p.meetingSpot, travelling: p.status == .awaiting)
                        .id(p.id)
                    SwapTicket(proposal: p, stations: stations,
                               onAccept: { accept(p) },
                               onDecline: { confirmDecline = true },
                               onOpen: { router.tab = p.status == .completed ? .myItem : .swaps })
                } else {
                    noLoop
                }
                tiles
            }
            .padding(.horizontal, Space.page)
            .padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Color.bone.ignoresSafeArea())
        .confirmationDialog("Decline this swap?", isPresented: $confirmDecline, titleVisibility: .visible) {
            Button("Decline swap", role: .destructive) {
                if let p = phase.proposal { withMotion(Motion.smooth) { store.decline(p.id) } }
            }
        } message: {
            Text("Everyone in this loop is released. This exact loop won't be proposed again.")
        }
        .sensoryFeedback(.warning, trigger: confirmDecline) { _, now in now }
    }

    private func accept(_ p: Proposal) {
        withMotion(Motion.bouncy) { store.accept(p.id) }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: Space.s) {
            HStack(spacing: 7) {
                Circle()
                    .fill(Color.swapGreen)
                    .overlay(Circle().strokeBorder(Color.ink, lineWidth: 4))
                    .frame(width: 20, height: 20)
                Text("swap")
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .tracking(-1)
                    .foregroundStyle(Color.ink)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Swap")
            .accessibilityAddTraits(.isHeader)
            Spacer()
            iconButton("clock", label: "Activity") { router.showActivity = true }
            iconButton("person", label: "Profile and settings") { router.showProfile = true }
        }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .bold))
        }
        .buttonStyle(ChunkyButtonStyle(kind: .secondary, height: 44))
        .frame(width: 50)
        .accessibilityLabel(label)
    }

    // MARK: Headline

    private func headline(_ phase: Phase) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title(phase))
                .font(.rounded(40, .heavy, relativeTo: .largeTitle))
                .tracking(-1.2)
                .foregroundStyle(Color.ink)
                .contentTransition(.opacity)
            Text(support(phase))
                .font(.body)
                .foregroundStyle(Color.stone)
                .fixedSize(horizontal: false, vertical: true)
        }
        .overlay(alignment: .leading) {
            if case .swapped = phase { ShapeBurst(trigger: burst).frame(width: 120) }
        }
        .onAppear { if case .swapped = phase { burst += 1 } }
        .accessibilityElement(children: .combine)
    }

    private func title(_ phase: Phase) -> String {
        switch phase {
        case .awaiting: "Your loop is ready"
        case .meet: "Time to meet"
        case .swapped: "Swapped"
        case .none: store.myItem == nil ? "Start your first swap" : (hasAvailablePicks ? "Ready to find a swap" : "Choose what you’d take")
        }
    }

    private func support(_ phase: Phase) -> String {
        switch phase {
        case .awaiting(let p):
            let waiting = p.decisions.values.filter { $0 == .pending }.count
            if p.decisions[store.me?.id ?? UUID()] == .accepted {
                return "You're in. Waiting on \(waiting) more \(waiting == 1 ? "person" : "people")."
            }
            return "\(p.size) people, one item each, one yes from all."
        case .meet(let p):
            return "Everyone accepted. Meet at \(p.meetingSpot)."
        case .swapped:
            return "The loop closed. Your item went to a new home and you got one back."
        case .none:
            return store.myItem == nil
                ? "Add something you’d like to give. Then choose the items you’d take in exchange."
                : (hasAvailablePicks ? "Your item and picks are ready. Review any offer in Swaps before accepting." : "Your item is listed. Open Wants to choose the items you’d accept in exchange.")
        }
    }

    // MARK: No loop

    private var unblocker: (Unblocker, Item)? {
        guard let me = store.me, store.myItem != nil else { return nil }
        let result = Unblockers.rank(me: me.id, items: store.items, wants: store.wants, proposals: store.proposals,
                                     participants: store.participants,
                                     includeTestParticipants: store.simulateTestParticipants,
                                     maxCycleLength: SwapStore.maxCycleLength, limit: 1)
        guard let pick = result.picks.first, let item = store.item(pick.itemID) else { return nil }
        return (pick, item)
    }

    private var hasAvailablePicks: Bool {
        store.myWants.acceptable.compactMap(store.item).contains { $0.availability == .available }
    }

    @ViewBuilder
    private var noLoop: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if store.myItem == nil {
                Button { router.tab = .myItem } label: {
                    Label("Offer an item", systemImage: "plus")
                }
                .buttonStyle(FirstRunButtonStyle())
            } else if !hasAvailablePicks {
                Button("Choose items") { router.tab = .wants }
                    .buttonStyle(FirstRunButtonStyle())
            } else {
                Button("Find my swap", action: find).buttonStyle(FirstRunButtonStyle())
            }
        }
        .padding(20)
        .matteCard()

        if let (pick, item) = unblocker {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Another item you could take")
                    .font(.rounded(22, .heavy, relativeTo: .title2))
                    .foregroundStyle(Color.ink)
                HStack(spacing: Space.s) {
                    Sticker(item: item, tone: .lilac, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.rounded(17, .heavy)).foregroundStyle(Color.ink).lineLimit(2)
                        Text(pick.reason).font(.footnote).foregroundStyle(Color.stone)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button("I'd take it") { withMotion(Motion.bouncy) { store.setAcceptable(item.id, true) } }
                    .buttonStyle(FirstRunButtonStyle(kind: .secondary))
            }
            .padding(20)
            .matteCard()
        }

        VStack(alignment: .leading, spacing: Space.s) {
            Text("Where to go").font(.rounded(22, .heavy, relativeTo: .title2))
                .accessibilityAddTraits(.isHeader)
            Text("My item holds what you’re offering. Wants helps you choose and rank what you’d take. Swaps holds your offers and handover details.")
                .foregroundStyle(Color.stone)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .matteCard()
    }

    private func find() {
        router.pendingFind = true
        router.tab = .swaps
    }

    // MARK: Tiles

    private var tiles: some View {
        let picks = store.myWants.acceptable.compactMap(store.item)
        let nearby = store.availableItems.filter { $0.ownerID != store.me?.id }
        return HStack(spacing: Space.s) {
            tile(count: picks.count, title: "Wants", items: picks, tone: .lilac) { router.tab = .wants }
            tile(count: nearby.count, title: "Discover", items: nearby, tone: .bone) { router.tab = .discover }
        }
    }

    private func tile(count: Int, title: String, items: [Item], tone: Sticker.Tone, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: -12) {
                    ForEach(Array(items.prefix(3).enumerated()), id: \.element.id) { i, item in
                        Sticker(item: item, tone: tone, size: 34)
                            .rotationEffect(.degrees(Double(i - 1) * 6))
                            .zIndex(Double(3 - i))
                    }
                    if items.isEmpty { Sticker(item: nil, symbol: "plus", tone: .bone, size: 34) }
                }
                .frame(height: 38)
                Text("\(count)")
                    .font(.rounded(34, .heavy, relativeTo: .title))
                    .foregroundStyle(Color.ink)
                    .contentTransition(.numericText())
                HStack {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    Spacer()
                    Image(systemName: "arrow.right").font(.system(size: 13, weight: .heavy)).foregroundStyle(Color.ink)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .matteCard(radius: 24)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("\(title), \(count)")
    }
}

/// Small press-down for card buttons.
private struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .offset(y: configuration.isPressed ? 2 : 0)
            .animation(.spring(response: 0.18, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Keeps the first-run actions readable when accessibility text needs several lines.
struct FirstRunButtonStyle: ButtonStyle {
    var kind: ChunkyButtonStyle.Kind = .primary
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if typeSize.isAccessibilitySize {
            let pressed = configuration.isPressed && isEnabled
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            configuration.label
                .font(.rounded(17, .heavy, relativeTo: .headline))
                .foregroundStyle(kind == .primary ? Color.onAccentInk : Color.ink)
                .multilineTextAlignment(.center)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Space.m)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(kind == .primary ? Color.swapGreen : Color.card, in: shape)
                .overlay {
                    if kind == .secondary { shape.strokeBorder(Color.ink, lineWidth: 2) }
                }
                .offset(y: pressed ? ChunkyButtonStyle.edge : 0)
                .background {
                    shape.fill(kind == .primary ? Color.swapGreenEdge : Color.ink)
                        .offset(y: ChunkyButtonStyle.edge)
                }
                .padding(.bottom, ChunkyButtonStyle.edge)
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.45)
                .animation(reduceMotion ? nil : .spring(response: 0.16, dampingFraction: 0.62), value: pressed)
        } else {
            ChunkyButtonStyle(kind: kind).makeBody(configuration: configuration)
        }
    }
}
