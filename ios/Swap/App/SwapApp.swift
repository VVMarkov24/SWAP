import SwiftUI
import SwapCore

@main
struct SwapApp: App {
    @UIApplicationDelegateAdaptor(MarketplaceBackgroundRefresh.self) private var marketplaceBackgroundRefresh
    @AppStorage("swapExperience") private var experience = ""
    @State private var store: SwapStore
    @State private var router = Router()
    @State private var intelligence = SwapIntelligence()
    @State private var showingLaunch = ChainLaunchOverlay.shouldPresent

    init() {
        let url = URL.documentsDirectory.appending(path: "swap-store.json")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-freshInstall") {
            try? FileManager.default.removeItem(at: url)
        }
        #endif
        _store = State(initialValue: SwapStore(persistence: url))
        #if DEBUG
        if let preview = DesignPreview.store() { _store = State(initialValue: preview) }
        #endif
        Appearance.configure()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if usesOfflineDemo {
                    RootView()
                        .environment(store)
                        .environment(router)
                        .environment(intelligence)
                        .task {
                            #if DEBUG
                            // `-designAccept 1`: accept the preview loop after a beat, for stamp screenshots.
                            if UserDefaults.standard.bool(forKey: "designAccept"), let p = store.myActiveProposal {
                                try? await Task.sleep(for: .seconds(2.5))
                                guard !Task.isCancelled else { return }
                                withMotion(Motion.bouncy) { store.accept(p.id) }
                            }
                            #endif
                        }
                        .task {
                            // Expiry and simulated test-participant responses.
                            while !Task.isCancelled {
                                try? await Task.sleep(for: .seconds(1))
                                guard !Task.isCancelled else { return }
                                store.tick()
                            }
                        }
                } else {
                    MarketplaceEntry()
                        .environment(intelligence)
                }
            }
            .allowsHitTesting(!showingLaunch)
            .accessibilityHidden(showingLaunch)
            .overlay {
                if showingLaunch {
                    ChainLaunchOverlay { showingLaunch = false }
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
        }
    }

    private var usesOfflineDemo: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-freshInstall") || arguments.contains("-designPreview") { return true }
        #endif
        if UserDefaults.standard.string(forKey: "swapServerURL") != nil { return false }
        return experience == "demo"
    }
}

enum AppTab: Hashable {
    case home, discover, swaps, myItem, wants
}

@MainActor @Observable
final class Router {
    var tab: AppTab = .home
    var showProfile = false
    /// Activity lives behind the clock button on Home, as a sheet.
    var showActivity = false
    /// Set by other tabs to start a search when the Swaps tab appears.
    var pendingFind = false
}

#if DEBUG
/// `-designPreview loop|picks|fresh` starts onboarded as "Velin" on the seeded community, in memory
/// only, so design screenshots skip onboarding. `loop` is `SwapStore.preview()` (a real engine-found
/// 3-person proposal), `picks` has an offer and two picks but no proposal, `fresh` has nothing offered.
@MainActor
enum DesignPreview {
    static func store() -> SwapStore? {
        guard let mode = UserDefaults.standard.string(forKey: "designPreview") else { return nil }
        if mode == "loop" { return SwapStore.preview() }
        let store = SwapStore(seed: 2026)
        store.onboard(name: "Velin", community: SwapStore.defaultCommunity)
        guard mode == "picks", let me = store.me else { return store }
        try? store.publish(Item(
            ownerID: me.id, title: "Logitech MX Anywhere 3 mouse",
            details: "Graphite wireless mouse, USB-C charging, works with up to three devices.",
            category: .tech, condition: .good, defects: "Light wear on the scroll wheel. Charging cable included.",
            handoverArea: "Center, Sea Garden entrance", symbol: "computermouse"))
        for word in ["skateboard", "lamp"] {
            if let item = store.availableItems.first(where: { $0.title.localizedCaseInsensitiveContains(word) }) {
                store.setAcceptable(item.id, true)
            }
        }
        return store
    }
}
#endif
