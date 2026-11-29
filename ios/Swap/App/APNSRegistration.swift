import UIKit

@MainActor
enum APNSRegistration {
    static var isEnabled: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "SWAPAPNSEnabled") as? String)?.uppercased() == "YES"
    }

    static func registerIfEnabled() {
        guard isEnabled else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }
}
