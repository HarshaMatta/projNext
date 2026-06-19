import Foundation
import Security

nonisolated struct KeychainService: Sendable {
    enum KeychainError: Error, Equatable {
        case storeFailed(OSStatus)
        case retrieveFailed(OSStatus)
        case invalidData
    }

    private static let service = "com.next.app.byok"

    static func store(apiKey: String, for provider: ExternalProvider) throws {
        let deleteQuery = baseQuery(for: provider)
        SecItemDelete(deleteQuery as CFDictionary)

        var addQuery = deleteQuery
        addQuery[kSecValueData as String] = Data(apiKey.utf8)

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.storeFailed(status)
        }
    }

    static func retrieve(for provider: ExternalProvider) throws -> String {
        var query = baseQuery(for: provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else {
            throw KeychainError.retrieveFailed(status)
        }
        guard
            let data = result as? Data,
            let apiKey = String(data: data, encoding: .utf8)
        else {
            throw KeychainError.invalidData
        }

        return apiKey
    }

    #if DEBUG
    static func delete(for provider: ExternalProvider) {
        SecItemDelete(baseQuery(for: provider) as CFDictionary)
    }
    #endif

    private static func baseQuery(for provider: ExternalProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.keychainAccount
        ]
    }
}
