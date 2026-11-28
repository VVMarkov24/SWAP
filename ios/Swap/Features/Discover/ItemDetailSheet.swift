import SwiftUI
import SwapCore

struct ItemDetailSheet: View {
    let itemID: UUID
    @Environment(SwapStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let item = store.item(itemID) {
                    detail(item)
                } else {
                    EmptyState(symbol: "questionmark.circle", title: "Item not found",
                               message: "It may have been withdrawn by its owner.") {
                        Button { dismiss() } label: { ActionLabel(title: "Close") }.secondaryAction()
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func detail(_ item: Item) -> some View {
        let owner = store.participant(item.ownerID)
        let picked = store.myWants.acceptable.contains(item.id)
        let available = item.availability == .available
        let isMine = item.ownerID == store.me?.id

        return ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                ItemArt(item: item, radius: Radius.card)
                    .aspectRatio(1.15, contentMode: .fit)

                VStack(alignment: .leading, spacing: Space.xs) {
                    Eyebrow(text: item.category.title, tint: .emerald)
                    Text(item.title)
                        .font(.serif(.title))
                        .foregroundStyle(Color.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if !item.details.isEmpty {
                        Text(item.details)
                            .font(.body)
                            .foregroundStyle(Color.stone)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                GlassCard(padding: Space.m) {
                    VStack(spacing: 0) {
                        FactRow(label: "Condition", value: item.condition.title, symbol: "sparkle")
                        Divider().overlay(Color.hairline)
                        FactRow(label: "Known defects", value: item.defects.isEmpty ? "None stated" : item.defects, symbol: "exclamationmark.magnifyingglass")
                        Divider().overlay(Color.hairline)
                        FactRow(label: "Handover area", value: item.handoverArea.isEmpty ? "Not set" : item.handoverArea, symbol: "mappin.and.ellipse")
                        Divider().overlay(Color.hairline)
                        FactRow(label: "Availability", value: item.availability.title, symbol: "circle.dashed")
                    }
                }

                HStack(spacing: Space.s) {
                    Avatar(participant: owner, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Offered by").font(.caption).foregroundStyle(Color.stone)
                        PersonName(participant: owner)
                    }
                    Spacer()
                }

                if !isMine {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Button {
                            withMotion(Motion.bouncy) { store.setAcceptable(item.id, !picked) }
                        } label: {
                            ActionLabel(title: picked ? "In your picks" : "I'd take this",
                                        symbol: picked ? "heart.fill" : "heart")
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .modifier(PickButtonStyle(picked: picked))
                        .disabled(!available && !picked)
                        .sensoryFeedback(.selection, trigger: picked)
                        .accessibilityHint(picked ? "Removes it from the items you'd accept" : "Adds it to the items you'd accept")

                        Text(available
                             ? "Only pick what you'd genuinely accept instead of your own item. Nothing is committed until a full loop is proposed and you accept it."
                             : "This item is no longer available, so it can't be part of a new swap.")
                            .font(.footnote)
                            .foregroundStyle(Color.stone)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.bottom, Space.xxl)
        }
    }
}

private struct PickButtonStyle: ViewModifier {
    let picked: Bool
    func body(content: Content) -> some View {
        if picked {
            content.secondaryAction()
        } else {
            content.primaryAction()
        }
    }
}
