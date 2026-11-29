import SwiftUI

/// Reports identify the exact listing or trader selected by the person using the app.
struct MarketplaceSafetyMenu: View {
    @Environment(MarketplaceStore.self) private var store
    let listingID: String?
    var listingTitle = "Item"
    let traders: [MarketplaceTrader]
    var onBlocked: () -> Void = {}
    @State private var reportTarget: MarketplaceSafetyTarget?
    @State private var blockTarget: MarketplaceTrader?
    @State private var working = false
    @State private var failure: String?

    private var otherTraders: [MarketplaceTrader] { traders.filter { $0.id != store.trader?.id } }

    var body: some View {
        Menu {
            if let listingID {
                Button("Report listing", systemImage: "flag") { reportTarget = .listing(id: listingID, title: listingTitle) }
            }
            ForEach(otherTraders) { trader in
                if otherTraders.count == 1 {
                    Button("Report trader", systemImage: "flag") { reportTarget = .trader(trader) }
                    Button("Block trader", systemImage: "person.crop.circle.badge.xmark", role: .destructive) { blockTarget = trader }
                } else {
                    Menu(trader.displayName) {
                        Button("Report trader", systemImage: "flag") { reportTarget = .trader(trader) }
                        Button("Block trader", systemImage: "person.crop.circle.badge.xmark", role: .destructive) { blockTarget = trader }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44, height: 44)
        }
        .disabled(working)
        .accessibilityLabel("More options for \(listingTitle)")
        .sheet(item: $reportTarget) { target in MarketplaceSafetyReport(target: target) }
        .confirmationDialog("Block \(blockTarget?.displayName ?? "this trader")?", isPresented: Binding(
            get: { blockTarget != nil }, set: { if !$0 { blockTarget = nil } }
        ), titleVisibility: .visible) {
            if let trader = blockTarget {
                Button("Block trader", role: .destructive) {
                    blockTarget = nil
                    working = true
                    Task {
                        defer { working = false }
                        do {
                            try await store.blockTrader(id: trader.id)
                            onBlocked()
                        } catch { failure = error.localizedDescription }
                    }
                }
            }
        } message: {
            Text("Their listings will be hidden and you won’t be matched again. Any delivery already underway remains available so it can be resolved.")
        }
        .alert("Couldn’t complete this action", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }
}

private struct MarketplaceSafetyReport: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let target: MarketplaceSafetyTarget
    @State private var reason = ""
    @State private var working = false
    @State private var sent = false
    @State private var failure: String?

    private var title: String {
        switch target {
        case .listing: "Report listing"
        case .trader: "Report trader"
        }
    }

    var body: some View {
        NavigationStack {
            MarketPage(title: sent ? "Report sent" : title) {
                if sent {
                    Text("Thanks for reporting this.").foregroundStyle(Color.stone)
                    Button("Done") { dismiss() }.buttonStyle(FirstRunButtonStyle())
                } else {
                    MarketCard {
                        MarketHeading(title: target.title)
                        Text("What happened?").font(.headline)
                        TextField("Describe the problem", text: $reason, axis: .vertical)
                            .lineLimit(3...8).marketField()
                            .accessibilityIdentifier("safety-report-reason")
                        Text("Include the details that explain your concern. Avoid sharing private contact information.")
                            .font(.footnote).foregroundStyle(Color.stone)
                    }
                    if let failure { Text(failure).foregroundStyle(Color.clay).accessibilityAddTraits(.updatesFrequently) }
                    Button(working ? "Sending…" : "Send report") {
                        working = true
                        failure = nil
                        Task {
                            defer { working = false }
                            do {
                                try await store.reportSafety(target, reason: reason.trimmingCharacters(in: .whitespacesAndNewlines))
                                sent = true
                            } catch { failure = error.localizedDescription }
                        }
                    }
                    .buttonStyle(FirstRunButtonStyle())
                    .disabled(working || reason.trimmingCharacters(in: .whitespacesAndNewlines).count < 5 || reason.count > 2000)
                }
            }
            .toolbar {
                if !sent { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() }.disabled(working) } }
            }
            .interactiveDismissDisabled(working)
        }
    }
}
