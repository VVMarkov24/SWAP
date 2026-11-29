import SwiftUI
import SwapCore

struct MarketplaceSwaps: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation

    var body: some View {
        MarketPage(title: "Swaps", subtitle: "Review what you give and receive before you decide.") {
            let current = store.offers.filter {
                ["open", "confirmed", "handover"].contains($0.status)
                    && !($0.status == "open" && $0.size == 2)
            }
            if current.isEmpty {
                MarketCard {
                    let deleting = store.accountDeletion?.status == "pending"
                    let needsMoreTraders = store.offers.contains { $0.status == "open" && $0.size == 2 }
                    MarketHeading(title: deleting ? "No active deliveries" : needsMoreTraders ? "More traders needed" : "No offers yet")
                    Text(deleting ? "Check your account deletion status in Profile." : needsMoreTraders
                         ? "Courier swaps are available for groups of three or more right now. Your item stays yours while more traders join."
                         : "Once published listings and picks form a loop, it will appear here.")
                        .foregroundStyle(Color.stone)
                }
            }
            ForEach(current) { offer in
                MarketplaceOfferCard(offer: offer, showHeadline: false)
            }
            if store.accountDeletion?.status != "pending" {
            Button("Find my swap") { navigation.run { try await store.refreshOffers() } }
                .buttonStyle(.chunkySecondary)
                .disabled(navigation.busy)
            }

            let history = store.offers.filter { !["open", "confirmed", "handover"].contains($0.status) }
            if !history.isEmpty { MarketHeading(title: "Recent swaps") }
            ForEach(history) { offer in
                MarketCard {
                    Text(offer.you.receives.title).font(.rounded(18, .heavy))
                    Text(historyStatus(offer.status)).foregroundStyle(Color.stone)
                    if offer.delivery?.mode == "custody_hub" {
                        Button("Delivery details") { navigation.offerID = offer.id }
                            .buttonStyle(.chunkySecondary)
                    }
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
                if store.accountDeletion?.status != "pending" {
                    HStack {
                        Spacer()
                        MarketplaceSafetyMenu(listingID: offer.you.receives.id, listingTitle: offer.you.receives.title, traders: offer.participants.map(\.trader))
                    }
                }
                if showHeadline {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(headline).font(.rounded(40, .heavy, relativeTo: .largeTitle)).tracking(-1.2)
                            .accessibilityAddTraits(.isHeader)
                        Text(subtitle).foregroundStyle(Color.stone).fixedSize(horizontal: false, vertical: true)
                    }
                }
                SwapTicket(
                    proposal: presentation.proposal, stations: presentation.stations,
                    onAccept: openDelivery,
                    onDecline: { confirmsDecline = true },
                    onOpen: {
                        if offer.status == "completed" {
                            navigation.tab = .myItem
                        } else {
                            navigation.tab = .swaps
                            navigation.offerID = offer.id
                        }
                    },
                    acceptTitle: "Review delivery",
                    acceptMessage: "Review the delivery costs and return terms before accepting.",
                    openTitle: offer.delivery?.mode == "legacy" ? "Open handover" : "Track delivery"
                )
                .disabled(navigation.busy)
                LoopMapCard(
                    stations: presentation.stations, place: offer.handover?.details?.place,
                    travelling: offer.status == "open"
                )
                .id(offer.id)
                if offer.status == "open", offer.you.decision == "accepted" {
                    Button("Delivery details", action: openDelivery).buttonStyle(.chunkySecondary)
                }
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

    private func openDelivery() {
        navigation.tab = .swaps
        navigation.offerID = offer.id
    }

    private var headline: String {
        switch offer.status {
        case "completed": "Swapped."
        case "handover": offer.delivery?.mode == "legacy" && offer.handover?.method == "meetup" ? "Time to meet" : "Your delivery"
        case "confirmed": "Everyone’s in"
        default: offer.you.decision == "accepted" ? "Waiting on the loop" : "Your loop is ready"
        }
    }

    private var subtitle: String {
        switch offer.status {
        case "completed": "Everyone received their item."
        case "handover":
            if offer.delivery?.mode == "legacy", let place = offer.handover?.details?.place {
                "Everyone accepted. Meet at \(place)."
            } else {
                "Follow your parcel and see what happens next."
            }
        case "confirmed": "Everyone accepted. Open delivery for your next step."
        default: "\(offer.size) people, one item each, one yes from all."
        }
    }

    private var offerPresentation: (proposal: Proposal, stations: [LoopStation])? {
        let canFinishLegacyPair = offer.size == 2 && offer.status == "handover"
            && (offer.delivery?.mode == "legacy" || offer.handover?.method != nil)
        guard let me = store.trader?.id, let id = UUID(uuidString: offer.id),
              ((3...5).contains(offer.size) || canFinishLegacyPair), offer.participants.count == offer.size else { return nil }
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
    @State private var code = ""
    @State private var verifyCancel = false
    let id: String

    var body: some View {
        NavigationStack {
            MarketPage(title: "Delivery") {
                if let offer = store.offers.first(where: { $0.id == id }) {
                    if offer.delivery?.mode == "legacy" || (offer.delivery == nil && offer.handover?.method != nil) {
                        instructions(offer)
                    } else if let delivery = offer.delivery, delivery.mode == "custody_hub" {
                        MarketplaceHubDelivery(offer: offer, delivery: delivery)
                            .id(delivery.terms?.version)
                    } else {
                        MarketCard {
                            Label("Delivery is being prepared", systemImage: "shippingbox")
                                .font(.rounded(22, .heavy, relativeTo: .title2))
                                .accessibilityAddTraits(.isHeader)
                            Text(offer.size == 2
                                ? "Courier delivery for two-person swaps is not available yet. Check back here before sending your item."
                                : "Delivery through the SWAP hub is not available for this group yet.")
                                .foregroundStyle(Color.stone)
                            Text("Keep your item with you until SWAP provides confirmed shipping instructions.")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    if offer.status == "completed", offer.delivery?.mode != "custody_hub" {
                        MarketCard {
                            MarketHeading(title: "Swapped.")
                            Text("Everyone received their item.").foregroundStyle(Color.stone)
                        }
                    }
                    if canCancel(offer) {
                        Button("Cancel swap") { verifyCancel = true }.buttonStyle(.chunkySecondary)
                            .confirmationDialog("Cancel this swap?", isPresented: $verifyCancel, titleVisibility: .visible) {
                                Button("Cancel swap", role: .destructive) {
                                    navigation.run { try await store.cancelOffer(id: id); dismiss() }
                                }
                            } message: {
                                Text("Your item will be released for other offers.")
                            }
                    }
                } else {
                    MarketCard { Text("This offer is no longer available.") }
                }
                Button("Done") { dismiss() }.buttonStyle(.chunkySecondary)
            }
            .refreshable { try? await store.refresh() }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func canCancel(_ offer: MarketplaceOffer) -> Bool {
        guard ["confirmed", "handover"].contains(offer.status), !offer.participants.contains(where: \.received) else { return false }
        if let delivery = offer.delivery { return delivery.canCancel }
        return offer.handover?.method != nil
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

private struct MarketplaceHubDelivery: View {
    @Environment(MarketplaceStore.self) private var store
    @Environment(MarketplaceNavigation.self) private var navigation
    @State private var selectedOffice = 0
    @State private var problem = ""
    @State private var reportingProblem = false
    @State private var contactName = ""
    @State private var phone = ""
    @State private var agreesToTerms = false
    @State private var courierProfilePrefilled = false
    @FocusState private var focusedField: Field?
    private enum Field: Hashable { case name, phone, problem }
    let offer: MarketplaceOffer
    let delivery: MarketplaceDelivery

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            MarketCard {
                Label(phaseTitle, systemImage: phaseSymbol)
                    .font(.rounded(22, .heavy, relativeTo: .title2))
                    .accessibilityAddTraits(.isHeader)
                Text(phaseMessage).foregroundStyle(Color.stone)
                if !delivery.available, offer.status != "completed" {
                    Label("Shipping is paused. Contact the hub before sending your item.", systemImage: "pause.circle")
                        .font(.subheadline.weight(.semibold))
                }
                if let issue = delivery.issueReason {
                    Label(issue, systemImage: "exclamationmark.circle")
                        .foregroundStyle(Color.clay)
                }
                if let raw = delivery.intakeDeadlineAt, let date = marketDate(raw) {
                    Text("Arrive at hub by \(date.formatted(.dateTime.day().month().hour().minute()))")
                        .font(.subheadline.weight(.semibold))
                }
            }
            if let terms = delivery.terms {
                termsCard(terms)
                if offer.status == "open", delivery.available, offer.you.decision != "accepted" {
                    if delivery.you?.consented == true {
                        MarketCard {
                            MarketHeading(title: "Delivery agreed")
                            Text("Your delivery details are saved. Accept the swap to join the loop.").foregroundStyle(Color.stone)
                            Button("Accept swap") { navigation.run { try await store.acceptOffer(id: offer.id) } }
                                .buttonStyle(.chunky)
                                .disabled(navigation.busy)
                        }
                    } else {
                        consentForm(terms)
                    }
                }
                if let office = delivery.you?.pickupOffice {
                    MarketCard {
                        MarketHeading(title: "Your pickup office")
                        Text("\(office.carrier.capitalized) · \(office.officeName)")
                        Text("Office \(office.officeId)").font(.footnote).foregroundStyle(Color.stone)
                    }
                }
                if let parcel = delivery.you?.giveParcel {
                    parcelCard(parcel, title: "The item you give")
                }
                if let parcel = delivery.you?.receiveParcel {
                    parcelCard(parcel, title: "The item you receive")
                }
                if delivery.you?.canAcknowledge == true {
                    MarketCard {
                        MarketHeading(title: "Check your item")
                        Text("Confirm once you have received the item and checked that its condition matches the listing. Report a problem below if something is wrong.")
                            .foregroundStyle(Color.stone)
                        Button("Confirm received") {
                            navigation.run { try await store.acknowledgeDelivery(offerID: offer.id) }
                        }
                        .buttonStyle(.chunky)
                        .disabled(navigation.busy)
                        .accessibilityIdentifier("delivery-confirm-received")
                    }
                } else if delivery.you?.receiptAcknowledged == true {
                    Label("You confirmed receipt", systemImage: "checkmark.circle.fill")
                        .font(.body.weight(.semibold))
                }
                MarketCard {
                    MarketHeading(title: "Need help with delivery?")
                    Text("Contact the hub before sending an item or collecting a parcel if something is wrong.")
                        .foregroundStyle(Color.stone)
                    Text(terms.contact).font(.body.weight(.semibold)).textSelection(.enabled)
                    if ["collecting", "released", "returning", "exception", "completed"].contains(delivery.phase ?? "") {
                        if reportingProblem {
                            Text(delivery.phase == "completed"
                                ? "The hub will review your report and contact you about the issue."
                                : "Reporting a problem pauses further parcel releases while the hub handles the issue.")
                                .font(.footnote).foregroundStyle(Color.stone)
                            TextField("Describe the delivery problem", text: $problem, axis: .vertical)
                                .lineLimit(3...6).marketField()
                                .focused($focusedField, equals: .problem)
                            Button("Send problem report") {
                                navigation.run {
                                    try await store.reportDeliveryProblem(offerID: offer.id, message: trimmed(problem))
                                    reportingProblem = false
                                    problem = ""
                                }
                            }
                            .buttonStyle(.chunky)
                            .disabled(navigation.busy || trimmed(problem).count < 5 || problem.count > 2000)
                        } else {
                            Button("Report a delivery problem") { reportingProblem = true }
                                .buttonStyle(.chunkySecondary)
                        }
                    }
                }
            } else {
                MarketCard {
                    Text("The delivery terms are unavailable. Refresh before accepting or sending your item.")
                    Button("Refresh delivery") { navigation.run { try await store.refresh() } }
                        .buttonStyle(.chunkySecondary)
                        .disabled(navigation.busy)
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done typing") { focusedField = nil }
                    .accessibilityIdentifier("delivery-keyboard-done")
            }
        }
    }

    private func termsCard(_ terms: MarketplaceDeliveryTerms) -> some View {
        MarketCard {
            MarketHeading(title: "Through \(terms.hubName)")
            Text("The hub checks every item. Parcels are released when every item in this swap has passed inspection.")
                .foregroundStyle(Color.stone)
            Text(terms.hubAddress).textSelection(.enabled)
            Text("Managed by \(terms.custodian)").font(.subheadline.weight(.semibold))
            Text(terms.operatingHours).font(.footnote).foregroundStyle(Color.stone)
            Divider()
            Text("Delivery and return costs").font(.body.weight(.semibold))
            Text(terms.fees).fixedSize(horizontal: false, vertical: true)
            Text("Your maximum delivery and return cost is \(terms.feeCap.amount.formatted(.currency(code: terms.feeCap.currency))).")
                .font(.subheadline.weight(.semibold))
            Text("If the swap cannot go ahead").font(.body.weight(.semibold))
            Text(terms.returnProcedure).foregroundStyle(Color.stone).fixedSize(horizontal: false, vertical: true)
            if delivery.intakeDeadlineAt == nil {
                Text("After everyone accepts, items must reach the hub within \(terms.intakeDeadlineHours) hours.")
                    .font(.footnote).foregroundStyle(Color.stone)
            }
        }
    }

    private func consentForm(_ terms: MarketplaceDeliveryTerms) -> some View {
        MarketCard {
            MarketHeading(title: "Where will you collect?")
            Text("Choose a staffed courier office. The hub uses these details to send your item to you.")
                .foregroundStyle(Color.stone)
            if terms.pickupOffices.isEmpty {
                Text("Pickup offices are unavailable. Refresh before accepting.").foregroundStyle(Color.stone)
            } else {
                Picker("Pickup office", selection: $selectedOffice) {
                    ForEach(terms.pickupOffices.indices, id: \.self) { index in
                        let office = terms.pickupOffices[index]
                        Text("\(office.officeName) · \(office.carrier.capitalized)").tag(index)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("delivery-pickup-office")
                .tint(Color.ink)
                .frame(minHeight: 44)
            }
            deliveryField("Your full name", text: $contactName, identifier: "delivery-contact-name", field: .name)
                .textContentType(.name)
            deliveryField("Mobile number", text: $phone, identifier: "delivery-phone", field: .phone)
                .textContentType(.telephoneNumber)
                .keyboardType(.phonePad)
            Text("Your contact details are shared with the hub for delivery.")
                .font(.footnote).foregroundStyle(Color.stone)
            if store.courierSettings.profile != nil {
                Label("Saved to your profile for next time", systemImage: "checkmark.circle")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.emerald)
            }
            Toggle("I agree to these delivery costs, the deadline and return terms.", isOn: $agreesToTerms)
                .accessibilityIdentifier("delivery-terms")
                .tint(Color.emerald)
                .fixedSize(horizontal: false, vertical: true)
            Button("Accept delivery and swap") {
                let input = MarketplaceDeliveryConsent(
                    termsVersion: terms.version,
                    pickupOffice: terms.pickupOffices[selectedOffice],
                    contactName: trimmed(contactName), phone: trimmed(phone)
                )
                navigation.run {
                    let profile = MarketplaceCourierProfile(
                        contactName: trimmed(contactName),
                        phone: trimmed(phone),
                        pickupOffice: terms.pickupOffices[selectedOffice]
                    )
                    try await store.saveCourierProfile(profile)
                    try await store.consentToDelivery(offerID: offer.id, input: input)
                    try await store.acceptOffer(id: offer.id)
                }
            }
            .buttonStyle(.chunky)
            .disabled(navigation.busy || !canConsent(terms))
            .accessibilityIdentifier("delivery-accept")
        }
        .onAppear { prefillSavedCourierProfile(terms) }
    }

    private func prefillSavedCourierProfile(_ terms: MarketplaceDeliveryTerms) {
        guard !courierProfilePrefilled else { return }
        courierProfilePrefilled = true
        guard let profile = store.courierSettings.profile else { return }
        contactName = profile.contactName
        phone = profile.phone
        if let index = terms.pickupOffices.firstIndex(where: {
            $0.officeId == profile.pickupOffice.officeId && $0.carrier == profile.pickupOffice.carrier
        }) {
            selectedOffice = index
        }
    }

    private func deliveryField(_ title: String, text: Binding<String>, identifier: String, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            TextField(title, text: text)
                .marketField()
                .accessibilityIdentifier(identifier)
                .focused($focusedField, equals: field)
                .submitLabel(.done)
                .onSubmit { focusedField = nil }
        }
    }

    private func canConsent(_ terms: MarketplaceDeliveryTerms) -> Bool {
        agreesToTerms && terms.pickupOffices.indices.contains(selectedOffice)
            && (2...150).contains(trimmed(contactName).count) && (6...40).contains(trimmed(phone).count)
    }

    private func trimmed(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func parcelCard(_ parcel: MarketplaceDeliveryParcel, title: String) -> some View {
        MarketCard {
            MarketHeading(title: title)
            Label(parcelTitle(parcel.status), systemImage: parcelSymbol(parcel.status))
                .font(.body.weight(.semibold))
            Text(parcelMessage(parcel.status)).foregroundStyle(Color.stone)
            if let tracking = parcel.trackingNumber {
                Text("\(parcel.carrier?.capitalized ?? "Courier") · \(tracking)")
                    .font(.subheadline.weight(.semibold)).textSelection(.enabled)
            }
            if let instructions = parcel.instructions {
                Text(instructions).fixedSize(horizontal: false, vertical: true)
            }
            if let raw = parcel.updatedAt, let date = marketDate(raw) {
                Text("Updated \(date.formatted(.dateTime.day().month().hour().minute()))")
                    .font(.footnote).foregroundStyle(Color.stone)
            }
        }
    }

    private var phaseTitle: String {
        switch delivery.phase {
        case "awaiting_consent": "Review your delivery"
        case "collecting": "Getting the swap together"
        case "released": "Your swap is on its way"
        case "returning": "Items are being returned"
        case "returned": "Items returned"
        case "completed": "Delivery complete"
        case "exception": "Delivery needs attention"
        default: "Delivery details"
        }
    }

    private var phaseMessage: String {
        switch delivery.phase {
        case "awaiting_consent": "\(delivery.consentedCount) of \(offer.size) people agreed to delivery. Everyone must accept before anyone sends an item."
        case "collecting": "Follow the hub’s instructions below. Every item must arrive and pass inspection before the swap leaves the hub."
        case "released":
            if delivery.you?.receiptAcknowledged == true {
                "You confirmed receipt. The swap finishes when everyone confirms their item."
            } else if delivery.you?.canAcknowledge == true {
                "Your parcel was delivered. Check your item and confirm receipt below."
            } else {
                "All items passed the hub’s checks. Follow your parcel below for collection."
            }
        case "returning": "This swap cannot go ahead. Follow the return of your own item below."
        case "returned": "The return process is complete. Check the parcel details below."
        case "completed": "Every item has reached its recipient."
        case "exception": "The hub is handling a delivery problem. Contact them using the details below."
        default: delivery.reason ?? "Check the delivery details before sending your item."
        }
    }

    private var phaseSymbol: String {
        switch delivery.phase {
        case "exception": "exclamationmark.circle"
        case "completed", "returned": "checkmark.circle"
        case "returning": "arrow.uturn.backward"
        default: "shippingbox"
        }
    }

    private func parcelTitle(_ status: String) -> String {
        switch status {
        case "awaiting_label": "Waiting for shipping instructions"
        case "inbound": "Shipping arranged to the hub"
        case "received": "At the hub"
        case "passed": "Inspection passed"
        case "outbound": "Shipping arranged to the recipient"
        case "delivered": "Delivered"
        case "return_pending": "Waiting for return instructions"
        case "returning": "Return arranged"
        case "returned": "Returned to its owner"
        case "not_sent": "Kept by its owner"
        default: "Delivery update"
        }
    }

    private func parcelMessage(_ status: String) -> String {
        switch status {
        case "awaiting_label": "Keep the item with you until the hub provides your shipping instructions."
        case "inbound": "Use the tracking number and shipping instructions below."
        case "received": "The hub has recorded receipt and is checking the item."
        case "passed": "The hub has checked this item. Release waits for every item in the swap."
        case "outbound": "Use the tracking number below to follow this parcel."
        case "delivered": "The hub recorded the courier’s delivery confirmation."
        case "return_pending": "The hub is arranging to return this item to its original owner."
        case "returning": "Follow the return using the tracking number below."
        case "returned": "The hub recorded this item’s return to its owner."
        case "not_sent": "This item did not enter the delivery process."
        default: "Refresh for the latest shipping instructions."
        }
    }

    private func parcelSymbol(_ status: String) -> String {
        switch status {
        case "passed", "delivered", "returned": "checkmark.circle"
        case "return_pending", "returning": "arrow.uturn.backward"
        case "received": "building.2"
        default: "shippingbox"
        }
    }
}
