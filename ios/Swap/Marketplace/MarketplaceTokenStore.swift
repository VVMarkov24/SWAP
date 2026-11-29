import Foundation
import Security

protocol MarketplaceTokenStore {
    func load(endpoint: URL) throws -> String?
    func save(_ token: String, endpoint: URL) throws
    func remove(endpoint: URL) throws
}

struct MarketplaceKeychainTokenStore: MarketplaceTokenStore {
    private let service: String

    init(service: String = "bg.claudex.swap.marketplace") { self.service = service }

    private func query(endpoint: URL) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: endpoint.absoluteString]
    }

    func load(endpoint: URL) throws -> String? {
        var attributes = query(endpoint: endpoint)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, let token = String(data: data, encoding: .utf8) else {
            throw MarketplaceCredentialError(status: status)
        }
        return token
    }

    func save(_ token: String, endpoint: URL) throws {
        let attributes = query(endpoint: endpoint)
        let data = Data(token.utf8)
        var status = SecItemUpdate(attributes as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = attributes
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw MarketplaceCredentialError(status: status) }
    }

    func remove(endpoint: URL) throws {
        let status = SecItemDelete(query(endpoint: endpoint) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw MarketplaceCredentialError(status: status) }
    }
}

private struct MarketplaceCredentialError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? { "Your marketplace session could not be saved securely (\(status))." }
}
