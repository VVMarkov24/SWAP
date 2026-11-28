import SwiftUI
import SwapCore

@main
struct SwapApp: App {
    @State private var store: SwapStore
    @State private var router = Router()
    @State private var intelligence = SwapIntelligence()

    init() {
        let url = URL.documentsDirectory.appending(path: "swap-store.json")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-freshInstall") {
            try? FileManager.default.removeItem(at: url)
        }
        #endif
        _store = State(initialValue: SwapStore(persistence: url))
        Appearance.configure()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(router)
                .environment(intelligence)
                .task {
                    // Expiry and simulated test-participant responses.
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        store.tick()
                    }
                }
        }
    }
}

enum AppTab: Hashable {
    case discover, swaps, myItem, wants, activity
}

@MainActor @Observable
final class Router {
    var tab: AppTab = .discover
    var showProfile = false
    /// Set by other tabs to start a search when the Swaps tab appears.
    var pendingFind = false
}
