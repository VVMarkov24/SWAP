import Foundation
import SwapCore

/// No-match helper: which extra listings, if the user also accepted them, could close a loop
/// given everyone's current picks. Pure graph ranking; the store's engine decides for real.
nonisolated enum Unblockers {

    /// Eligibility mirrors `SwapStore.findSwaps()`: people and items in live proposals are out, test participants
    /// are out when the simulation is off, each person offers their oldest available item, and only edges to
    /// offered items count.
    static func rank(me: UUID, items: [Item], wants: [UUID: Wants], proposals: [Proposal] = [],
                     participants: [Participant] = [], includeTestParticipants: Bool = true,
                     maxCycleLength: Int = 5, limit: Int = 3) -> UnblockerResult {
        let live = proposals.filter(\.isLive)
        let busyPeople = Set(live.flatMap(\.participantIDs))
        let busyItems = Set(live.flatMap(\.itemIDs))
        let testers = Set(participants.filter(\.isTestParticipant).map(\.id))

        var offered: [UUID: Item] = [:]   // owner -> their one offered item
        for item in items.sorted(by: { $0.createdAt < $1.createdAt }) where item.availability == .available {
            guard !busyItems.contains(item.id), !busyPeople.contains(item.ownerID) else { continue }
            if !includeTestParticipants, testers.contains(item.ownerID) { continue }
            if offered[item.ownerID] == nil { offered[item.ownerID] = item }
        }
        guard let myItem = offered[me] else {
            let note = busyPeople.contains(me)
                ? "You're already in a live swap proposal. Finish or decline it first."
                : "Offer an item first. Every loop needs one item from you."
            return UnblockerResult(picks: [], note: note)
        }
        let ownerOf = Dictionary(offered.values.map { ($0.id, $0.ownerID) }, uniquingKeysWith: { first, _ in first })

        // Edge P -> Q when P accepts Q's offered item. Walk it backwards from me:
        // distance[Q] = fewest hand-offs for Q's item chain to reach my item.
        var acceptedBy: [UUID: [UUID]] = [:]   // owner -> participants who accept their item
        for (participant, wanted) in wants where offered[participant] != nil {
            for itemID in Set(wanted.acceptable) {
                guard let owner = ownerOf[itemID], owner != participant else { continue }
                acceptedBy[owner, default: []].append(participant)
            }
        }
        var distance: [UUID: Int] = [me: 0]
        var frontier = [me]
        while !frontier.isEmpty {
            var next: [UUID] = []
            for node in frontier {
                for participant in (acceptedBy[node] ?? []).sorted(by: { $0.uuidString < $1.uuidString })
                where distance[participant] == nil {
                    distance[participant] = distance[node]! + 1
                    next.append(participant)
                }
            }
            frontier = next
        }

        let wantedByAnyone = (acceptedBy[me] ?? []).isEmpty == false
        guard wantedByAnyone else {
            return UnblockerResult(picks: [], note: "Nobody has picked your \(myItem.title) yet, so no extra pick can open a loop right now. A clear photo and honest description help.")
        }

        let alreadyAccepted = Set(wants[me]?.acceptable ?? [])
        let relevance = Dictionary(
            WantsMatcher.basicScores(for: wants[me]?.request ?? "", in: Array(offered.values)).map { ($0.item.id, $0.score) },
            uniquingKeysWith: max)

        let picks = offered.values
            .compactMap { item -> Unblocker? in
                guard item.ownerID != me, !alreadyAccepted.contains(item.id),
                      let hops = distance[item.ownerID] else { return nil }
                let loopSize = hops + 1
                guard loopSize <= maxCycleLength else { return nil }
                return Unblocker(itemID: item.id, ownerID: item.ownerID, loopSize: loopSize,
                                 reason: reason(loopSize: loopSize, relevant: (relevance[item.id] ?? 0) > 0))
            }
            .sorted { lhs, rhs in
                if lhs.loopSize != rhs.loopSize { return lhs.loopSize < rhs.loopSize }
                let l = relevance[lhs.itemID] ?? 0, r = relevance[rhs.itemID] ?? 0
                if l != r { return l > r }
                return lhs.itemID.uuidString < rhs.itemID.uuidString
            }
            .prefix(max(0, limit))

        return UnblockerResult(
            picks: Array(picks),
            note: picks.isEmpty
                ? "You already accept every item that could lead back to yours within \(maxCycleLength) people."
                : nil)
    }

    private static func reason(loopSize: Int, relevant: Bool) -> String {
        var text = loopSize == 2
            ? "Its owner already picked your item, so this would make a direct swap."
            : "Could open a \(loopSize)-person loop: its owner's picks lead back to your item."
        if relevant { text += " Also close to what you asked for." }
        return text
    }
}
