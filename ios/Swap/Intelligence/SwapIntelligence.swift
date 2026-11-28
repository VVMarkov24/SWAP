import Foundation
import FoundationModels
import Observation
import os
import SwapCore

/// The app's on-device AI layer. It suggests; the user decides.
///
/// - Runs only on this device: Vision, Apple Foundation Models when available, deterministic keyword rules otherwise.
///   No network calls.
/// - Never writes to the store. Suggestions and unblockers become preferences only when the user confirms them
///   (e.g. `store.setAcceptable(id, true)` from the UI).
/// - Every call finishes within `timeout` (default 8 s) and falls back to the deterministic basic path.
@MainActor @Observable
final class SwapIntelligence {

    /// True when Apple's on-device model is ready and allowed. Drives the "AI on this device" / "Basic suggestions" label.
    private(set) var isOnDeviceModelAvailable = false

    /// Kill switch (e.g. a Settings toggle). Off forces the basic path everywhere.
    var allowOnDeviceModel: Bool {
        didSet { refreshAvailability() }
    }

    /// Short honest label for the UI.
    var statusLabel: String { isOnDeviceModelAvailable ? "AI on this device" : "Basic suggestions" }

    /// Path and latency of the most recent call.
    private(set) var lastRun: IntelligenceRun?

    /// Last on-device model error, for a debug overlay. Nil after a successful model call.
    private(set) var lastModelError: String?

    /// Model calls still running, including ones abandoned at the deadline (generation can't be stopped
    /// mid-way and blocks the next request). While one runs, new calls go straight to the basic path.
    @ObservationIgnored private var modelCallsInFlight = 0

    /// Same for image classification, so repeated photo picks don't stack Vision work.
    @ObservationIgnored private var visionCallsInFlight = 0

    let timeout: Duration

    @ObservationIgnored private let log = Logger(subsystem: "app.swap", category: "intelligence")

    init(timeout: Duration = .seconds(8), allowOnDeviceModel: Bool = true) {
        self.timeout = timeout
        self.allowOnDeviceModel = allowOnDeviceModel
        refreshAvailability()
    }

    /// Re-reads model availability (it changes when Apple Intelligence finishes downloading or is switched off).
    func refreshAvailability() {
        let available = allowOnDeviceModel && SystemLanguageModel.default.availability == .available
        if available != isOnDeviceModelAvailable { isOnDeviceModelAvailable = available }
    }

    // MARK: 1. Photo -> listing draft

    /// Suggested title and category from a photo, plus a fixed neutral question about condition and defects.
    /// Deterministic (Vision labels + tables); never states condition or defects. Empty if the photo isn't
    /// recognised, Vision is busy with an earlier photo, or it runs past `timeout`.
    func draft(from imageData: Data) async -> ListingDraft {
        let started = ContinuousClock.now
        var labels: [ListingDrafter.Label] = []
        if visionCallsInFlight == 0 {
            visionCallsInFlight += 1
            labels = await withDeadline(timeout) { [self] in
                defer { Task { @MainActor in self.visionCallsInFlight -= 1 } }
                return await ListingDrafter.labels(from: imageData)
            } ?? []
        }
        record("draft", .basic, since: started, fellBack: false)
        return ListingDrafter.basicDraft(labels: labels)
    }

    // MARK: 2. Natural-language wants -> suggestions

    /// Ranked suggestions drawn only from `items` (pass `store.availableItems`).
    /// Unavailable items and items matching a deal-breaker are never suggested.
    func suggestions(for request: String, in items: [Item], dealBreakers: [String] = [], limit: Int = 5) async -> [Suggestion] {
        await suggestions(for: request, matching: WantsMatcher.eligible(items, dealBreakers: dealBreakers), limit: limit)
    }

    /// Rank a snapshot that the caller has already checked for listing eligibility.
    func suggestions(for request: String, matching items: [some WantsListing], limit: Int = 5) async -> [Suggestion] {
        let started = ContinuousClock.now
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<UUID>()
        let eligible = items.filter { seen.insert($0.id).inserted }
        let limit = min(limit, WantsMatcher.maxCandidates)
        guard !request.isEmpty, !eligible.isEmpty, limit > 0 else { return [] }

        refreshAvailability()
        if isOnDeviceModelAvailable,
           let picks = await runModel(started: started, { try await WantsMatcher.modelSuggestions(for: request, in: eligible, limit: limit) }),
           !picks.isEmpty {
            record("suggestions", .onDevice, since: started, fellBack: false)
            return picks
        }
        let basic = WantsMatcher.basicSuggestions(for: request, in: eligible, limit: limit)
        record("suggestions", .basic, since: started, fellBack: isOnDeviceModelAvailable)
        return basic
    }

    // MARK: 3. No-match helper

    /// Up to `limit` extra listings that could open a loop for `me` given everyone's current picks.
    /// Pass `store.me!.id`, `store.items`, `store.wants`, `store.proposals`, `store.participants` and
    /// `store.simulateTestParticipants` so eligibility matches the engine. Shortest loops first, then closest
    /// to the user's request. Pure ranking: the store's engine decides once the user confirms a pick.
    func unblockers(me: UUID, items: [Item], wants: [UUID: Wants], proposals: [Proposal] = [],
                    participants: [Participant] = [], includeTestParticipants: Bool = true,
                    maxCycleLength: Int = 5, limit: Int = 3) async -> UnblockerResult {
        let started = ContinuousClock.now
        let result = Unblockers.rank(me: me, items: items, wants: wants, proposals: proposals, participants: participants,
                                     includeTestParticipants: includeTestParticipants,
                                     maxCycleLength: maxCycleLength, limit: limit)
        record("unblockers", .basic, since: started, fellBack: false)
        return result
    }

    // MARK: 4. Explain a proposal

    /// Instant template sentence, safe to show before `explain` returns.
    func templateExplanation(of proposal: Proposal, for me: UUID, items: [Item], participants: [Participant]) -> String {
        ProposalExplainer.template(proposal, for: me, items: items, participants: participants)
    }

    /// One plain-English line from `me`'s point of view, e.g. "You give your Sony headphones to Maria and get
    /// Velin's Keychron keyboard. 3 people, nobody pays." Deterministic template: the on-device model garbled
    /// facts in evals, and this sentence sits on the accept/decline card.
    func explain(_ proposal: Proposal, for me: UUID, items: [Item], participants: [Participant]) async -> String {
        let started = ContinuousClock.now
        let line = ProposalExplainer.template(proposal, for: me, items: items, participants: participants)
        record("explain", .basic, since: started, fellBack: false)
        return line
    }

    // MARK: Prewarm

    /// Optional: call when the Wants screen appears. Cheap hint to load the model early.
    /// Measured: in a freshly booted simulator model calls still time out for roughly the first minute
    /// (they fall back to basic, flagged "busy"/"timed out"); after that, ~2-4 s per call.
    func prewarm() {
        refreshAvailability()
        guard isOnDeviceModelAvailable else { return }
        LanguageModelSession(instructions: WantsMatcher.instructions).prewarm()
    }

    /// Runs a model call in whatever is left of this call's budget. Nil on error, timeout, cancellation of the
    /// calling task (handled in `withDeadline`), a busy model, or too little time left, so the caller falls back.
    /// Internal (not private) so `IntelligenceEvals` can drive it with a fake operation.
    func runModel<T: Sendable>(started: ContinuousClock.Instant,
                                       _ operation: @escaping @Sendable () async throws -> T) async -> T? {
        // 500 ms margin: in a cold simulator the hop back after the deadline took up to ~450 ms.
        let remaining = timeout - (ContinuousClock.now - started) - .milliseconds(500)
        guard modelCallsInFlight == 0 else { lastModelError = "busy"; return nil }
        guard remaining >= .milliseconds(500) else { lastModelError = "no time left"; return nil }
        modelCallsInFlight += 1
        let result: Result<T, any Error>? = await withDeadline(remaining) { [self] in
            defer { Task { @MainActor in self.modelCallsInFlight -= 1 } }
            do { return .success(try await operation()) } catch { return .failure(error) }
        }
        switch result {
        case .success(let value)?:
            // The kill switch may have been flipped while the model ran.
            guard allowOnDeviceModel, !Task.isCancelled else { lastModelError = "discarded"; return nil }
            lastModelError = nil
            return value
        case .failure(let error)?:
            lastModelError = String(describing: error)
            log.error("model call failed: \(String(describing: error), privacy: .private)")
            return nil
        case nil:
            lastModelError = Task.isCancelled ? "cancelled" : "timed out"
            return nil
        }
    }

    private func record(_ operation: String, _ source: IntelligenceSource, since started: ContinuousClock.Instant, fellBack: Bool) {
        let elapsed = ContinuousClock.now - started
        let ms = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
        lastRun = IntelligenceRun(operation: operation, source: source, milliseconds: ms, fellBack: fellBack)
        log.info("\(operation, privacy: .public) via \(source.rawValue, privacy: .public) in \(ms) ms fellBack=\(fellBack)")
    }
}
