import Foundation
import Security

/// Stores user-managed provider credentials in the system Keychain, never in UserDefaults.
nonisolated enum KeychainManager {
    enum Key: String, CaseIterable, Sendable {
        case anthropicAPIKey = "anthropic_api_key"
        case openAIAPIKey = "openai_api_key"
        case geminiAPIKey = "gemini_api_key"
    }

    enum KeychainError: Error, Equatable, Sendable {
        case operationFailed(OSStatus)
        case invalidStoredValue
    }

    private static let service = "com.matta.Next.ai-provider-keys"

    /// Reads a key, returning `success(nil)` when the user has not configured that provider.
    static func apiKey(for key: Key) -> Result<String?, KeychainError> {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        switch status {
        case errSecSuccess:
            guard
                let data = item as? Data,
                let value = String(data: data, encoding: .utf8)
            else {
                return .failure(.invalidStoredValue)
            }
            return .success(value)
        case errSecItemNotFound:
            return .success(nil)
        default:
            return .failure(.operationFailed(status))
        }
    }

    /// Saves a non-empty key. Passing an empty value removes the existing key instead.
    static func setAPIKey(_ value: String, for key: Key) -> Result<Void, KeychainError> {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedValue.isEmpty else {
            return deleteAPIKey(for: key)
        }

        let query = baseQuery(for: key)
        let attributes = [kSecValueData as String: Data(trimmedValue.utf8)]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)

        switch updateStatus {
        case errSecSuccess:
            return .success(())
        case errSecItemNotFound:
            var addQuery = query
            addQuery[kSecValueData as String] = Data(trimmedValue.utf8)
            #if os(iOS) || os(visionOS)
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            #endif
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            return addStatus == errSecSuccess ? .success(()) : .failure(.operationFailed(addStatus))
        default:
            return .failure(.operationFailed(updateStatus))
        }
    }

    /// Removes a provider credential. Removing an absent key is treated as success.
    static func deleteAPIKey(for key: Key) -> Result<Void, KeychainError> {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        switch status {
        case errSecSuccess, errSecItemNotFound:
            return .success(())
        default:
            return .failure(.operationFailed(status))
        }
    }

    private static func baseQuery(for key: Key) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue
        ]
    }
}
