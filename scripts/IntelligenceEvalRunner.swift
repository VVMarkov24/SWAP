import Foundation
import SwapCore

@main
struct IntelligenceEvalRunner {
    @MainActor static func main() async {
        let cases = await IntelligenceEvals.runFixtureCases()
        let failures = cases.filter { !$0.passed }
        for failure in failures {
            print("FAIL: \(failure.name)")
            if !failure.detail.isEmpty { print("  \(failure.detail)") }
        }
        print("Fixtures: \(cases.count - failures.count)/\(cases.count) passed")
        guard failures.isEmpty else { exit(EXIT_FAILURE) }
        guard CommandLine.arguments.contains("--live") else { return }

        let inventory = SwapStore.preview().availableItems
        let prompts = IntelligenceEvals.wantsCases + IntelligenceEvals.heldOutCases
        let rows = await IntelligenceEvals.wantsTable(items: inventory, live: true, cases: prompts)
        for row in rows {
            let picks = row.picks.isEmpty ? "(none)" : row.picks.joined(separator: ", ")
            let wrong = row.wrong.isEmpty ? "" : " | unexpected: \(row.wrong.joined(separator: ", "))"
            let source = row.source?.rawValue ?? "no picks"
            print("\(row.prompt): \(picks) [\(source), \(row.milliseconds) ms]\(wrong)")
        }
        let hits = rows.filter(\.hit).count
        let recall = rows.reduce(0) { $0 + $1.recall } / Double(rows.count)
        let onDevice = rows.filter { $0.source == .onDevice }.count
        print("Wants: hit@3 \(hits)/\(rows.count), recall@5 \(String(format: "%.2f", recall)), on-device picks \(onDevice)/\(rows.count)")
        if onDevice == 0 {
            print("No on-device picks were observed. Check Apple Intelligence availability or try again after the simulator warms up.")
            exit(EXIT_FAILURE)
        }
    }
}
