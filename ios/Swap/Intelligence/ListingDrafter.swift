import Foundation
import SwapCore
import Vision

/// Photo -> listing draft: Vision labels mapped to a title and category by fixed tables.
/// Never states condition or defects; the draft always asks the owner the same neutral question.
///
/// No language model here, by measurement: it chose weaker labels for titles ("Printed page" over a 70% "book"),
/// and none of its 4 descriptions passed an allow-list check against the labels (e.g. "played by plucking
/// strings" isn't in any label). With the title, category and question fixed, it had nothing left to add.
nonisolated enum ListingDrafter {

    static let conditionQuestion =
        "What condition is it in, and are there any scratches, marks, missing parts or faults?"

    struct Label: Sendable, Hashable {
        let identifier: String
        let confidence: Float
    }

    // MARK: Vision

    /// Top classifier labels, most confident first. Empty if the image can't be read.
    @concurrent static func labels(from imageData: Data, limit: Int = 8) async -> [Label] {
        // In the simulator this throws ("Failed to create espresso context"), and forcing the CPU returns the same
        // labels for every photo, so the simulator gets no labels and an empty draft. Real devices work.
        guard let observations = try? await ClassifyImageRequest().perform(on: imageData) else { return [] }
        return observations
            .filter { ($0.confidence >= 0.12 && Lexicon.labelCategory[$0.identifier] != nil) || $0.confidence >= 0.5 }
            .sorted { $0.confidence > $1.confidence }
            .prefix(limit)
            .map { Label(identifier: $0.identifier, confidence: $0.confidence) }
    }

    // MARK: Basic path

    static func basicDraft(labels: [Label]) -> ListingDraft {
        let usable = labels.filter { Lexicon.labelCategory[$0.identifier] != nil }
        let category = Lexicon.category(forLabels: usable.map { ($0.identifier, $0.confidence) })
        // Name it after the most confident specific label in the winning category, else any specific label, else a broad one.
        let specific = usable.filter { !Lexicon.broadLabels.contains($0.identifier) }
        let named = specific.first { Lexicon.labelCategory[$0.identifier] == category }
            ?? specific.first
            ?? usable.first
        return ListingDraft(
            title: named.map { Lexicon.humanize($0.identifier) } ?? "",
            category: category,
            details: "",
            conditionQuestion: conditionQuestion,
            labels: labels.map(\.identifier),
            source: .basic
        )
    }
}
