import BackgroundTasks
import Foundation
import UIKit
import UserNotifications

@MainActor
final class MarketplaceBackgroundRefresh: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static let taskIdentifier = "com.claudex.swap.marketplace-refresh"
    static let shared = MarketplaceBackgroundRefresh()

    private weak var store: MarketplaceStore?
    private var hasSavedSession = false
    private let retryKey = "swap.marketplace.background-refresh.failures"

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in Self.shared.handle(refreshTask) }
        }
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.notification.request.content.userInfo["destination"] as? String == "swaps" {
            UserDefaults.standard.set(true, forKey: "swap.notifications.openSwaps")
            NotificationCenter.default.post(name: .swapOpenSwaps, object: nil)
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func attach(_ store: MarketplaceStore) {
        guard store.isConnected else { return }
        self.store = store
        hasSavedSession = true
        scheduleNextRefresh()
    }

    func detach(_ store: MarketplaceStore) {
        guard self.store === store || self.store?.hasBackgroundSessionIdentity != true else { return }
        self.store = nil
        hasSavedSession = false
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
    }

    func scheduleNextRefresh() {
        guard store?.isConnected == true || hasSavedSession else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
            return
        }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        let failures = UserDefaults.standard.integer(forKey: retryKey)
        let minutes = failures == 0 ? 15 : min(12 * 60, 15 * (1 << min(failures, 6)))
        request.earliestBeginDate = Date(timeIntervalSinceNow: TimeInterval(minutes * 60))
        try? BGTaskScheduler.shared.submit(request)
    }

    private func handle(_ task: BGAppRefreshTask) {
        let activeStore = (store?.hasBackgroundSessionIdentity == true ? store : nil) ?? makeColdLaunchStore()
        var refresh: Task<Void, Never>?
        task.expirationHandler = { refresh?.cancel() }
        refresh = Task { @MainActor [weak self] in
            guard let activeStore else {
                self?.hasSavedSession = false
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
                task.setTaskCompleted(success: false)
                return
            }
            do {
                try await activeStore.refreshForBackground()
                self?.finishRefresh(using: activeStore)
                UserDefaults.standard.set(0, forKey: self?.retryKey ?? "swap.marketplace.background-refresh.failures")
                task.setTaskCompleted(success: !Task.isCancelled)
            } catch {
                UserDefaults.standard.set(
                    UserDefaults.standard.integer(forKey: self?.retryKey ?? "swap.marketplace.background-refresh.failures") + 1,
                    forKey: self?.retryKey ?? "swap.marketplace.background-refresh.failures"
                )
                self?.finishRefresh(using: activeStore)
                task.setTaskCompleted(success: false)
            }
        }
    }

    private func finishRefresh(using attemptedStore: MarketplaceStore) {
        if let attachedStore = store, attachedStore !== attemptedStore, attachedStore.hasBackgroundSessionIdentity {
            hasSavedSession = true
            scheduleNextRefresh()
            return
        }
        guard attemptedStore.hasBackgroundSessionIdentity else {
            if store === attemptedStore || store?.hasBackgroundSessionIdentity != true {
                store = nil
                hasSavedSession = false
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
            }
            return
        }
        store = attemptedStore
        hasSavedSession = true
        scheduleNextRefresh()
    }

    private func makeColdLaunchStore() -> MarketplaceStore? {
        let configured = UserDefaults.standard.string(forKey: "swapMarketplaceEndpoint")
            ?? (Bundle.main.object(forInfoDictionaryKey: "SWAPMarketplaceURL") as? String)
            ?? ""
        guard let components = URLComponents(string: configured),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.scheme?.lowercased() == "https" else { return nil }
        guard let endpoint = components.url else { return nil }
        return MarketplaceStore(baseURL: endpoint)
    }
}

extension Notification.Name {
    static let swapOpenSwaps = Notification.Name("swap.open-swaps")
}
