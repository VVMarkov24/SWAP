import SwiftUI
import SwapCore

struct DiscoverView: View {
    @Environment(SwapStore.self) private var store
    @State private var query = ""
    @State private var category: ItemCategory?
    @State private var selected: Item?

    private var picks: Set<UUID> { Set(store.myWants.acceptable) }

    private var categories: [ItemCategory] {
        let present = Set(store.availableItems.map(\.category))
        return ItemCategory.allCases.filter(present.contains)
    }

    private var filtered: [Item] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return store.availableItems.filter { item in
            (category == nil || item.category == category)
            && (q.isEmpty || item.title.localizedCaseInsensitiveContains(q)
                || item.details.localizedCaseInsensitiveContains(q)
                || item.category.title.localizedCaseInsensitiveContains(q))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Text("\(store.availableItems.count) items available in \(store.community)")
                        .font(.subheadline)
                        .foregroundStyle(Color.stone)
                        .padding(.horizontal, Space.page)
                        .contentTransition(.numericText())

                    if !categories.isEmpty { chips }

                    content
                }
                .padding(.top, Space.xs)
                .padding(.bottom, Space.xxl)
            }
            .navigationTitle("Discover")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search items")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { ProfileButton() } }
            .glowBackground()
            .sheet(item: $selected) { item in
                ItemDetailSheet(itemID: item.id)
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: Space.xs) {
                HStack(spacing: Space.xs) {
                    Chip(title: "All", isSelected: category == nil) {
                        withMotion(Motion.snappy) { category = nil }
                    }
                    ForEach(categories) { c in
                        Chip(title: c.title, symbol: c.symbol, isSelected: category == c) {
                            withMotion(Motion.snappy) { category = category == c ? nil : c }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .scrollIndicators(.hidden)
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
    }

    @ViewBuilder private var content: some View {
        if store.availableItems.isEmpty {
            EmptyState(symbol: "square.grid.2x2",
                       title: "Nothing listed yet",
                       message: "No one in \(store.community) has an item on offer right now. Yours could be the first.") { EmptyView() }
                .padding(.top, Space.xxl)
        } else if filtered.isEmpty {
            ContentUnavailableView.search(text: query)
                .padding(.top, Space.xl)
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)],
                      alignment: .leading, spacing: Space.l) {
                ForEach(filtered) { item in
                    Button { selected = item } label: {
                        ItemCard(item: item, owner: store.participant(item.ownerID), isPicked: picks.contains(item.id))
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.horizontal, Space.page)
            .motion(Motion.smooth, value: filtered.map(\.id))
        }
    }
}

private struct ItemCard: View {
    let item: Item
    let owner: Participant?
    let isPicked: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ItemArt(item: item)
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    if isPicked {
                        Image(systemName: "heart.fill")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(Color.onAccentInk)
                            .frame(width: 30, height: 30)
                            .background(Color.swapGreen, in: .circle)
                            .overlay(Circle().strokeBorder(Color.ink, lineWidth: 1.5))
                            .padding(10)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .motion(Motion.bouncy, value: isPicked)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                Text(item.condition.title + (item.handoverArea.isEmpty ? "" : " · \(item.handoverArea)"))
                    .font(.caption)
                    .foregroundStyle(Color.stone)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if owner?.isTestParticipant == true {
                    Text("Test participant")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.onAccentInk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.lilac, in: .rect(cornerRadius: 6))
                }
            }
            .padding(.horizontal, 2)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title), \(item.condition.title)\(isPicked ? ", in your picks" : "")")
        .accessibilityHint("Shows details")
    }
}

#Preview {
    DiscoverView()
        .environment(SwapStore.preview())
        .environment(Router())
}
