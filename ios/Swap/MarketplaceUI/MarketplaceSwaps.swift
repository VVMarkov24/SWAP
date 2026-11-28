import SwiftUI
import SwapCore

struct MarketplaceSwaps: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation

    var body: some View {
        MarketPage(title: "Swaps", subtitle: "Review what you give and receive before you decide.") {
            let current = store.offers.filter { ["open", "confirmed", "handover"].contains($0.status) }
            if current.isEmpty {
                MarketCard {
                    MarketHeading(title: "No offers yet")
                    Text("Once published listings and picks form a loop, it will appear here.")
                        .foregroundStyle(Color.stone)
                }
            }
            ForEach(current) { offer in
                MarketplaceOfferCard(offer: offer, showHeadline: false)
            }
            Button("Find my swap") { navigation.run { try await store.refreshOffers() } }
                .buttonStyle(.chunkySecondary)
                .disabled(navigation.busy)

            let history = store.offers.filter { !["open", "confirmed", "handover"].contains($0.status) }
            if !history.isEmpty { MarketHeading(title: "Recent swaps") }
            ForEach(history) { offer in
                MarketCard {
                    Text(offer.you.receives.title).font(.rounded(18, .heavy))
                    Text(historyStatus(offer.status)).foregroundStyle(Color.stone)
                }
            }
        }
        .refreshable { try? await store.refresh() }

    }

    private func historyStatus(_ status: String) -> String {
        switch status {
        case "completed": "Swapped"
        case "declined": "Declined"
        case "expired": "Expired"
        case "canceled": "Canceled"
        default: status.capitalized
        }
    }
}

struct MarketplaceOfferCard: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation
    @State private var confirmsDecline = false
    @State private var burst = 0
    let offer: MarketplaceOffer
    let showHeadline: Bool

    var body: some View {
        if let presentation = offerPresentation {
            VStack(alignment: .leading, spacing: 16) {
                if showHeadline {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(headline).font(.rounded(40, .heavy, relativeTo: .largeTitle)).tracking(-1.2)
                            .accessibilityAddTraits(.isHeader)
                        Text(subtitle).foregroundStyle(Color.stone).fixedSize(horizontal: false, vertical: true)
                    }
                }
                LoopMapCard(
                    stations: presentation.stations, place: offer.handover?.details?.place,
                    travelling: offer.status == "open"
                )
                .id(offer.id)
                SwapTicket(
                    proposal: presentation.proposal, stations: presentation.stations,
                    onAccept: { navigation.run { try await store.acceptOffer(id: offer.id) } },
                    onDecline: { confirmsDecline = true },
                    onOpen: {
                        if offer.status == "completed" {
                            navigation.tab = .myItem
                        } else {
                            navigation.tab = .swaps
                            navigation.offerID = offer.id
                        }
                    }
                )
                .disabled(navigation.busy)
            }
            .overlay(alignment: .top) {
                if burst > 0 { ShapeBurst(trigger: burst).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .onChange(of: offer.status) { _, status in
                if status == "completed" { burst += 1 }
            }
            .confirmationDialog("Decline this swap?", isPresented: $confirmsDecline, titleVisibility: .visible) {
                Button("Decline swap", role: .destructive) {
                    navigation.run { try await store.declineOffer(id: offer.id) }
                }
            } message: {
                Text("This exact loop will be released. Other offers stay open.")
            }
        }
    }

    private var headline: String {
        switch offer.status {
        case "completed": "Swapped."
        case "handover": offer.handover?.method == "delivery" ? "Time to deliver" : "Time to meet"
        case "confirmed": "Everyone’s in"
        default: offer.you.decision == "accepted" ? "Waiting on the loop" : "Your loop is ready"
        }
    }

    private var subtitle: String {
        switch offer.status {
        case "completed": "Everyone confirmed receipt."
        case "handover":
            if let place = offer.handover?.details?.place { "Everyone accepted. Meet at \(place)." }
            else { "Everyone accepted. Open handover for the details." }
        case "confirmed": "Everyone accepted. Choose how to hand over the items."
        default: "\(offer.size) people, one item each, one yes from all."
        }
    }

    private var offerPresentation: (proposal: Proposal, stations: [LoopStation])? {
        guard let me = store.trader?.id, let id = UUID(uuidString: offer.id),
              (2...5).contains(offer.size), offer.participants.count == offer.size else { return nil }
        let status: ProposalStatus = switch offer.status {
        case "confirmed": .confirmed
        case "handover": .handover
        case "completed": .completed
        default: .awaiting
        }
        var current = me
        var visited = Set<String>()
        var stations: [LoopStation] = []
        var legs: [Leg] = []
        var decisions: [UUID: Decision] = [:]
        for _ in 0..<offer.size {
            guard visited.insert(current).inserted,
                  let participant = offer.participants.first(where: { $0.trader.id == current }),
                  let receiver = offer.participants.first(where: { $0.receives.id == participant.gives.id }),
                  let personID = UUID(uuidString: current),
                  let receiverID = UUID(uuidString: receiver.trader.id),
                  let item = presentItem(id: participant.gives.id, owner: current, title: participant.gives.title, category: participant.gives.category)
            else { return nil }
            let decision = Decision(rawValue: participant.decision) ?? .pending
            decisions[personID] = decision
            legs.append(Leg(giver: personID, receiver: receiverID, item: item.id))
            stations.append(LoopStation(
                id: personID, name: current == me ? "You" : participant.trader.displayName,
                isMe: current == me, isTest: participant.trader.isTest,
                decision: decision, gives: item, givesToMe: receiver.trader.id == me
            ))
            current = receiver.trader.id
        }
        guard current == me else { return nil }
        return (Proposal(id: id, legs: legs, decisions: decisions, status: status,
                         expiresAt: marketDate(offer.expiresAt) ?? .now), stations)
    }
}

struct MarketplaceHandoverScreen: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation
    @Environment(\.dismiss) private var dismiss
    @State private var method = "meetup"
    @State private var place = ""
    @State private var time = Date.now.addingTimeInterval(3_600)
    @State private var carrier = ""
    @State private var note = ""
    @State private var code = ""
    @State private var verifyCancel = false
    let id: String

    var body: some View {
        MarketPage(title: "Handover") {
            if let offer = store.offers.first(where: { $0.id == id }) {
                if offer.status == "confirmed" { plan }
                if offer.status == "handover" { instructions(offer) }
                if offer.status == "completed" {
                    MarketCard {
                        MarketHeading(title: "Swapped.")
                        Text("Everyone confirmed receipt.").foregroundStyle(Color.stone)
                    }
                }
                if ["confirmed", "handover"].contains(offer.status), !offer.participants.contains(where: \.received) {
                    Button("Cancel swap") { verifyCancel = true }.buttonStyle(.chunkySecondary)
                        .confirmationDialog("Cancel this swap?", isPresented: $verifyCancel, titleVisibility: .visible) {
                            Button("Cancel swap", role: .destructive) {
                                navigation.run { try await store.cancelOffer(id: id); dismiss() }
                            }
                        }
                }
            } else {
                MarketCard { Text("This offer is no longer available.") }
            }
            Button("Done") { dismiss() }.buttonStyle(.chunkySecondary)
        }
        .refreshable { try? await store.refresh() }
    }

    private var plan: some View {
        MarketCard {
            MarketHeading(title: "Choose how to hand over")
            Picker("Method", selection: $method) {
                Text("Meetup").tag("meetup")
                Text("Delivery").tag("delivery")
            }
            .pickerStyle(.segmented)
            if method == "meetup" {
                TextField("Meeting place", text: $place).marketField()
                DatePicker("Time", selection: $time, in: Date.now...)
            } else {
                Text("Arrange delivery with the other traders, then share confirmation codes.").foregroundStyle(Color.stone)
                TextField("Carrier (optional)", text: $carrier).marketField()
                TextField("Note (optional)", text: $note).marketField()
            }
            Button("Save handover") {
                let input = method == "meetup"
                    ? MarketplaceHandoverInput(method: method, place: place, at: ISO8601DateFormatter().string(from: time))
                    : MarketplaceHandoverInput(method: method, carrier: nonempty(carrier), note: nonempty(note))
                navigation.run { try await store.setHandover(offerID: id, input: input) }
            }
            .buttonStyle(.chunky)
            .disabled(navigation.busy || (method == "meetup" && (place.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 || place.count > 200)))
        }
    }

    @ViewBuilder
    private func instructions(_ offer: MarketplaceOffer) -> some View {
        if let handover = offer.handover {
            MarketCard {
                MarketHeading(title: handover.method == "delivery" ? "Delivery details" : "Meetup details")
                if let place = handover.details?.place { Text(place) }
                if let raw = handover.details?.at, let date = marketDate(raw) {
                    Text(date.formatted(.dateTime.weekday().month().day().hour().minute())).foregroundStyle(Color.stone)
                }
                if let carrier = handover.details?.carrier { Text(carrier) }
                if let note = handover.details?.note { Text(note).foregroundStyle(Color.stone) }
            }
            if let share = handover.codeToShare {
                MarketCard {
                    MarketHeading(title: "Share with \(offer.you.givesTo.displayName)")
                    Text(share).font(.rounded(36, .heavy)).monospacedDigit().textSelection(.enabled)
                    Text("Give this code when they receive your item.").foregroundStyle(Color.stone)
                }
            }
            MarketCard {
                MarketHeading(title: "Confirm your item")
                if offer.you.received {
                    Label("Receipt confirmed", systemImage: "checkmark.circle.fill")
                } else if handover.codeLocked {
                    Text("Too many attempts. Check with the trader who gave you the item.").foregroundStyle(Color.stone)
                } else {
                    Text("Enter the code from \(offer.you.receivesFrom.displayName).").foregroundStyle(Color.stone)
                    TextField("Four-digit code", text: $code)
                        .keyboardType(.numberPad)
                        .marketField()
                        .onChange(of: code) { _, value in code = String(value.filter { "0123456789".contains($0) }.prefix(4)) }
                    Text("\(handover.codeAttemptsLeft) attempts left").font(.footnote).foregroundStyle(Color.stone)
                    Button("Confirm received") {
                        navigation.run { try await store.confirmReceived(offerID: id, code: code) }
                    }
                    .buttonStyle(.chunky)
                    .disabled(code.count != 4 || navigation.busy)
                }
            }
        }
    }
}
