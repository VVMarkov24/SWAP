import Foundation
import SwapCore

/// Where a result came from, so the UI can label it honestly.
nonisolated enum IntelligenceSource: String, Sendable, Hashable {
    /// Apple Foundation Models, running on this device.
    case onDevice
    /// Deterministic keyword and label rules. No model involved.
    case basic
}

/// A suggested listing built from a photo. The user edits and confirms every field.
/// It deliberately has no condition or defects: only the owner can state those.
nonisolated struct ListingDraft: Sendable, Hashable {
    var title: String
    var category: ItemCategory
    /// Short neutral description of what the object is. Empty when nothing was recognised.
    var details: String
    /// Always shown to the user, always the same neutral question. Asks them to state condition and defects.
    var conditionQuestion: String
    /// What the image classifier saw, most confident first. Shown for transparency.
    var labels: [String]
    /// Always `.basic` today: drafting is deterministic (see ListingDrafter). Kept for API stability.
    var source: IntelligenceSource

    var recognised: Bool { !labels.isEmpty }
}

/// An existing, available listing that may fit the user's wants.
/// It is a proposal only: nothing counts until the user confirms it (store.setAcceptable).
nonisolated struct Suggestion: Identifiable, Sendable, Hashable {
    var id: UUID { itemID }
    let itemID: UUID
    /// One line, built only from facts in the listing.
    let reason: String
    let score: Double
    let source: IntelligenceSource
}

/// A listing that, if the user also accepted it, could open a swap loop given everyone's current picks.
/// The matching engine in the store makes the real decision.
nonisolated struct Unblocker: Identifiable, Sendable, Hashable {
    var id: UUID { itemID }
    let itemID: UUID
    let ownerID: UUID
    /// People in the shortest loop this pick could open, including the user.
    let loopSize: Int
    let reason: String
}

nonisolated struct UnblockerResult: Sendable, Hashable {
    let picks: [Unblocker]
    /// Plain explanation when `picks` is empty.
    let note: String?
}

/// Last call's path and latency, for the debug overlay and evals.
nonisolated struct IntelligenceRun: Sendable, Hashable {
    let operation: String
    let source: IntelligenceSource
    let milliseconds: Int
    /// True when the on-device model was tried but failed, timed out or produced ungrounded output.
    let fellBack: Bool
}
