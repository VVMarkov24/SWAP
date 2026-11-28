import SwiftUI
import SwapCore

enum Communities {
    static let all = ["Burgas Free University", "Prof. Asen Zlatarov University", "Burgas — Lazur & Center"]
}

struct OnboardingView: View {
    @Environment(SwapStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0
    @State private var name = ""
    @State private var community = Communities.all[0]
    @FocusState private var nameFocused: Bool

    private let pageCount = 4

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                IntroPage(isActive: page == 0).tag(0)
                LoopPage(isActive: page == 1).tag(1)
                ConsentPage(isActive: page == 2).tag(2)
                SetupPage(name: $name, community: $community, nameFocused: $nameFocused).tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .mask {
                // Soft edge where long text (large Dynamic Type) scrolls under the footer.
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
                }
            }
            .motion(Motion.smooth, value: page)

            footer
        }
        .glowBackground(1.2)
        .sensoryFeedback(.selection, trigger: page)
    }

    private var footer: some View {
        VStack(spacing: Space.l) {
            PageDots(count: pageCount, index: page)
            Button {
                if page < pageCount - 1 {
                    withMotion(Motion.smooth) { page += 1 }
                } else {
                    begin()
                }
            } label: {
                ActionLabel(title: page < pageCount - 1 ? "Continue" : "Begin swapping")
            }
            .primaryAction()
            .disabled(page == pageCount - 1 && trimmedName.isEmpty)
            .accessibilityHint(page == pageCount - 1 && trimmedName.isEmpty ? "Enter a display name first" : "")
        }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.s)
        .padding(.bottom, Space.m)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func begin() {
        guard !trimmedName.isEmpty else { nameFocused = true; return }
        Haptics.success()
        store.onboard(name: trimmedName, community: community)
    }
}

private struct PageDots: View {
    let count: Int
    let index: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == index ? Color.emerald : Color.stone.opacity(0.3))
                    .frame(width: i == index ? 22 : 7, height: 7)
            }
        }
        .motion(Motion.snappy, value: index)
        .accessibilityElement()
        .accessibilityLabel("Page \(index + 1) of \(count)")
    }
}

/// Shared layout for the explanation pages: art on top, serif headline, one paragraph.
private struct ExplainPage<Art: View>: View {
    let eyebrow: String
    let title: String
    let message: String
    @ViewBuilder var art: Art
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                art
                    .frame(maxWidth: .infinity)
                    .frame(height: typeSize.isAccessibilitySize ? 220 : 320)
                VStack(alignment: .leading, spacing: Space.s) {
                    Eyebrow(text: eyebrow, tint: .emerald)
                    Text(title)
                        .font(.serif(.largeTitle))
                        .foregroundStyle(Color.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message)
                        .font(.body)
                        .foregroundStyle(Color.stone)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Space.l + 4)
            .padding(.top, Space.xxl)
            .padding(.bottom, Space.l)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct IntroPage: View {
    let isActive: Bool
    @State private var drawn = false
    @State private var rotation: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ExplainPage(eyebrow: "Cashless exchange",
                    title: "Trade what you have for what you want.",
                    message: "Add something in My item. Choose what you’d take in Wants. SWAP looks for a trade, and you decide whether to accept it.") {
            VStack(spacing: Space.l) {
                LogoMark(size: 148, rotation: rotation, drawn: drawn)
                Wordmark(size: 44)
                    .opacity(drawn ? 1 : 0)
                    .offset(y: drawn ? 0 : 8)
                    .motion(Motion.smooth.delay(0.5), value: drawn)
            }
        }
        .task(id: isActive) {
            guard isActive else { return }
            if reduceMotion { drawn = true; return }
            try? await Task.sleep(for: .milliseconds(250))
            drawn = true
            try? await Task.sleep(for: .milliseconds(1100))
            withAnimation(Motion.spin) { rotation += 360 }
        }
    }
}

private struct LoopPage: View {
    let isActive: Bool
    private static let ids = (0..<3).map { _ in UUID() }

    var body: some View {
        ExplainPage(eyebrow: "How a swap works",
                    title: "A few people can make a trade work.",
                    message: "You give your item to one person and receive something you picked, sometimes from another person. SWAP connects up to five people in one trade.") {
            if isActive {
                CycleRing(
                    nodes: [
                        RingNode(id: Self.ids[0], name: "You", symbol: "person.fill", isMe: true),
                        RingNode(id: Self.ids[1], name: "A neighbour", symbol: "person.fill"),
                        RingNode(id: Self.ids[2], name: "A classmate", symbol: "person.fill"),
                    ],
                    tokens: [
                        RingToken(id: UUID(), symbol: "book.closed.fill", title: "Book"),
                        RingToken(id: UUID(), symbol: "headphones", title: "Headphones"),
                        RingToken(id: UUID(), symbol: "lamp.desk.fill", title: "Lamp"),
                    ],
                    accessibilitySummary: "Illustration: you give a book to a neighbour, the neighbour gives headphones to a classmate, the classmate gives a lamp to you."
                )
                .frame(maxWidth: 320)
                .transition(.opacity)
            } else {
                Color.clear.frame(height: 300)
            }
        }
    }
}

private struct ConsentPage: View {
    let isActive: Bool
    @State private var shown = false

    var body: some View {
        ExplainPage(eyebrow: "Consent first",
                    title: "Nothing moves until everyone says yes.",
                    message: "Review each offer in Swaps. Everyone must accept before you arrange a handover and confirm it with a four-digit code.") {
            VStack(spacing: Space.s) {
                ForEach(Array(["You", "A neighbour", "A classmate"].enumerated()), id: \.offset) { i, who in
                    HStack(spacing: Space.s) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color.onAccent, Color.jade)
                            .symbolEffect(.bounce, value: shown)
                        Text(who).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                        Spacer()
                        Text("Accepted").font(.subheadline).foregroundStyle(Color.stone)
                    }
                    .padding(.horizontal, Space.m)
                    .frame(height: 60)
                    .glassCard(radius: 20)
                    .opacity(shown ? 1 : 0)
                    .offset(y: shown ? 0 : 14)
                    .motion(Motion.bouncy.delay(Double(i) * 0.08), value: shown)
                }
            }
            .frame(maxWidth: 340)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Illustration: all three people have accepted.")
        }
        .task(id: isActive) {
            guard isActive else { return }
            try? await Task.sleep(for: .milliseconds(200))
            shown = true
        }
    }
}

private struct SetupPage: View {
    @Binding var name: String
    @Binding var community: String
    var nameFocused: FocusState<Bool>.Binding

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.s) {
                    Eyebrow(text: "No account needed", tint: .emerald)
                    Text("Try a practice swap")
                        .font(.serif(.largeTitle))
                        .foregroundStyle(Color.ink)
                    Text("Pick a demo community and a display name. The items belong to labelled test participants so you can explore how SWAP works.")
                        .font(.body)
                        .foregroundStyle(Color.stone)
                }

                VStack(spacing: Space.xs) {
                    ForEach(Communities.all, id: \.self) { option in
                        Button {
                            withMotion(Motion.snappy) { community = option }
                        } label: {
                            HStack(spacing: Space.s) {
                                Image(systemName: option.contains("Lazur") ? "building.2" : "graduationcap")
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(Color.emerald)
                                    .frame(width: 28)
                                Text(option)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(Color.ink)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: community == option ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(community == option ? Color.emerald : Color.stone.opacity(0.5))
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .padding(.horizontal, Space.m)
                            .frame(minHeight: 60)
                            .contentShape(.rect)
                        }
                        .buttonStyle(PressableStyle())
                        .glassCard(radius: 20, tint: community == option ? Color.brandMint.opacity(0.25) : nil)
                        .accessibilityAddTraits(community == option ? .isSelected : [])
                    }
                }
                .sensoryFeedback(.selection, trigger: community)

                VStack(alignment: .leading, spacing: Space.xs) {
                    Eyebrow(text: "Display name")
                    TextField("e.g. Maria", text: $name)
                        .font(.title3.weight(.medium))
                        .textContentType(.givenName)
                        .submitLabel(.done)
                        .focused(nameFocused)
                        .padding(.horizontal, Space.m)
                        .frame(minHeight: 56)
                        .glassCard(radius: 18)
                        .accessibilityLabel("Display name")
                }
            }
            .padding(.horizontal, Space.l + 4)
            .padding(.top, Space.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

#Preview {
    OnboardingView()
        .environment(SwapStore.preview())
}
