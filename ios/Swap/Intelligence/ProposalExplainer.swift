import Foundation
import SwapCore

/// Plain-English one-liner for a proposal, from the user's point of view.
/// Template only: every name, item and number comes from the proposal. In evals the on-device model
/// garbled or dropped facts in 7 of 7 tries (see EVALS.md), so it is not used here.
nonisolated enum ProposalExplainer {

    struct Facts: Sendable, Hashable {
        let giveTitle: String
        let receiverName: String
        let getTitle: String
        let giverName: String
        let people: Int
        let includesTestParticipants: Bool
    }

    static func facts(_ proposal: Proposal, for me: UUID, items: [Item], participants: [Participant]) -> Facts? {
        guard let give = proposal.leg(givenBy: me), let get = proposal.leg(receivedBy: me) else { return nil }
        let itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let people = Dictionary(participants.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let giveItem = itemsByID[give.item], let getItem = itemsByID[get.item],
              let receiver = people[give.receiver], let giver = people[get.giver] else { return nil }
        let involved = Set(proposal.legs.flatMap { [$0.giver, $0.receiver] })
        return Facts(
            giveTitle: giveItem.title, receiverName: firstName(receiver.name),
            getTitle: getItem.title, giverName: firstName(giver.name),
            people: involved.count,
            includesTestParticipants: involved.contains { people[$0]?.isTestParticipant == true })
    }

    static func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    static func tail(_ facts: Facts) -> String {
        var text = "\(facts.people) people, nobody pays."
        if facts.includesTestParticipants { text += " Includes simulated test participants." }
        return text
    }

    static func template(_ proposal: Proposal, for me: UUID, items: [Item], participants: [Participant]) -> String {
        guard let facts = facts(proposal, for: me, items: items, participants: participants) else {
            return "A swap between \(Set(proposal.legs.flatMap { [$0.giver, $0.receiver] }).count) people. Nobody pays."
        }
        return template(facts)
    }

    static func template(_ facts: Facts) -> String {
        "You give your \(facts.giveTitle) to \(facts.receiverName) and get \(facts.giverName)'s \(facts.getTitle). " + tail(facts)
    }
}
