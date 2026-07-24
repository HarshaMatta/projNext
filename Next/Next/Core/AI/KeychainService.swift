import Foundation
import Security

nonisolated struct KeychainService: Sendable {
    enum KeychainError: Error, Equatable {
        case storeFailed(OSStatus)
        case retrieveFailed(OSStatus)
        case invalidData
    }

    private static let service = "com.next.app.byok"

    static func store(apiKey: String, for provider: AIProvider) throws {
        let deleteQuery = baseQuery(for: provider)
        SecItemDelete(deleteQuery as CFDictionary)

        var addQuery = deleteQuery
        addQuery[kSecValueData as String] = Data(apiKey.utf8)

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.storeFailed(status)
        }
    }

    static func retrieve(for provider: AIProvider) throws -> String {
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

    static func delete(for provider: AIProvider) {
        SecItemDelete(baseQuery(for: provider) as CFDictionary)
    }

    private static func baseQuery(for provider: AIProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.keychainAccount
        ]
    }
}

nonisolated enum KeychainCredentialMigration {
    static let completionDefaultsKey = "Next.ai.didMigrateProviderKeysToBYOK"

    static func migrateIfNeeded(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: completionDefaultsKey) else { return }

        for provider in AIProvider.allCases {
            guard let legacyKey = provider.legacyKeychainKey else { continue }

            switch KeychainManager.apiKey(for: legacyKey) {
            case let .success(legacyValue):
                guard let legacyValue, !legacyValue.isEmpty else { continue }

                do {
                    _ = try KeychainService.retrieve(for: provider)
                } catch KeychainService.KeychainError.retrieveFailed(errSecItemNotFound) {
                    do {
                        try KeychainService.store(apiKey: legacyValue, for: provider)
                    } catch {
                        return
                    }
                } catch {
                    return
                }

                guard case .success = KeychainManager.deleteAPIKey(for: legacyKey) else {
                    return
                }
            case .failure:
                return
            }
        }

        defaults.set(true, forKey: completionDefaultsKey)
    }
}
