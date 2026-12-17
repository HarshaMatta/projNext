import Foundation
import NextDomain
import Security
import NextStorage

enum NativeAccountError: LocalizedError, Equatable {
    case configuration, callback, response, credentials, sessionExpired, accountMismatch
    var errorDescription: String? {
        switch self {
        case .configuration: "This build needs its Supabase URL and publishable key to sign in."
        case .callback: "Sign-in was interrupted. Start Sign in with Apple again."
        case .response: "The account service could not confirm your workspace. Try again."
        case .credentials: "Your session could not be read or saved in Keychain. Try again."
        case .sessionExpired: "Sign in with Apple again to resume synchronization."
        case .accountMismatch: "Use the same Apple account to resume sync. To switch accounts, sign out first."
        }
    }
}

struct NativeAccountSession: Codable {
    let project: URL
    let binding: WorkspaceBinding
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
}

enum NativeAccountKeychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.matta.Next.account",
        kSecAttrAccount as String: "active",
        kSecUseDataProtectionKeychain as String: true
    ]

    static func load() throws -> NativeAccountSession? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw NativeAccountError.credentials }
        return try JSONDecoder().decode(NativeAccountSession.self, from: data)
    }

    static func save(_ session: NativeAccountSession) throws {
        let data = try JSONEncoder().encode(session)
        let fields = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw NativeAccountError.credentials }
    }

    static func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw NativeAccountError.credentials }
    }
}

private final class AccountRedirectPolicy: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                willPerformHTTPRedirection response: HTTPURLResponse,
                                newRequest request: URLRequest,
                                completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct OwnerConnection: Decodable, Identifiable {
    struct Grant: Decodable {
        struct Projects: Decodable {
            let includeInbox: Bool
            let projectIds: [DomainID]
        }
        let projects: Projects
        let capabilities: [String]
    }

    let id: DomainID
    let workspaceId: DomainID
    let provider: String
    let status: String
    let revokedAt: String?
    let grant: Grant

    var active: Bool { status == "active" && revokedAt == nil }
}

struct NativeAccountClient {
    let project: URL
    let publishableKey: String
    private static let transport = URLSession(configuration: .ephemeral, delegate: AccountRedirectPolicy(), delegateQueue: nil)

    private let data: (URLRequest) async throws -> Data

    init(project: URL, publishableKey: String, data: ((URLRequest) async throws -> Data)? = nil) {
        self.project = project
        self.publishableKey = publishableKey
        self.data = data ?? Self.loadData
    }

    static func configured() throws -> Self {
        guard let origin = Bundle.main.object(forInfoDictionaryKey: "NextSupabaseURL") as? String,
              let url = URL(string: origin), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              ["", "/"].contains(url.path),
              let key = Bundle.main.object(forInfoDictionaryKey: "NextSupabasePublishableKey") as? String,
              !key.isEmpty else { throw NativeAccountError.configuration }
        return Self(project: url, publishableKey: key)
    }

    func connections(binding: WorkspaceBinding, token: String) async throws -> [OwnerConnection] {
        struct Page: Decodable {
            let items: [OwnerConnection]
            let nextPageToken: String?
        }
        let url = project.appending(path: "functions/v1/v2/connections").appending(queryItems: [
            URLQueryItem(name: "workspaceId", value: binding.workspaceId.rawValue),
            URLQueryItem(name: "limit", value: "500")
        ])
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let page = try JSONDecoder().decode(Page.self, from: await data(request))
        guard page.nextPageToken == nil, page.items.count <= 500,
              Set(page.items.map(\.id)).count == page.items.count,
              page.items.allSatisfy({ $0.workspaceId == binding.workspaceId }) else {
            throw NativeAccountError.response
        }
        return page.items
    }

    func syncTransport() -> URLSessionSyncTransport {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpAdditionalHeaders = ["apikey": publishableKey]
        let transport = URLSession(configuration: configuration, delegate: AccountRedirectPolicy(), delegateQueue: nil)
        return URLSessionSyncTransport(baseURL: project.appending(path: "functions/v1"), session: transport, entityTypes: [.task, .project, .workSession], projectPlanning: true)
    }

    private struct Tokens: Decodable {
        struct User: Decodable { let id: UUID }
        let access_token: String
        let refresh_token: String
        let expires_in: Int
        let user: User
    }

    private struct Profile: Decodable {
        struct Principal: Decodable { let kind: String; let subjectUserId: UUID; let workspaceId: DomainID }
        struct Workspace: Decodable { let id: DomainID; let ownerUserId: UUID }
        let principal: Principal
        let workspace: Workspace
    }

    private static func loadData(_ request: URLRequest) async throws -> Data {
        let (bytes, response) = try await Self.transport.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw NativeAccountError.response }
        guard (200..<300).contains(http.statusCode) else {
            let isRefresh = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                .queryItems?.contains(.init(name: "grant_type", value: "refresh_token")) == true
            if isRefresh { throw refreshError(status: http.statusCode, bytes: bytes) }
            throw NativeAccountError.response
        }
        return bytes
    }

    static func refreshError(status: Int, bytes: Data) -> NativeAccountError {
        if status == 401 { return .sessionExpired }
        if (400...499).contains(status), status != 429,
           let reply = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
           let code = reply["error_code"] as? String ?? reply["code"] as? String,
           ["refresh_token_not_found", "refresh_token_already_used", "session_not_found", "session_expired"].contains(code) {
            return .sessionExpired
        }
        return .response
    }

    private func tokens(grant: String, fields: [String: String]) async throws -> Tokens {
        let url = project.appending(path: "auth/v1/token").appending(queryItems: [.init(name: "grant_type", value: grant)])
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        let tokens = try JSONDecoder().decode(Tokens.self, from: await data(request))
        guard !tokens.access_token.isEmpty, !tokens.refresh_token.isEmpty, tokens.expires_in > 0 else {
            throw NativeAccountError.response
        }
        return tokens
    }

    func signIn(idToken: String, nonce: String, expecting binding: WorkspaceBinding? = nil) async throws -> NativeAccountSession {
        let result = try await tokens(grant: "id_token", fields: ["provider": "apple", "id_token": idToken, "nonce": nonce])
        if let binding, result.user.id != binding.subject { throw NativeAccountError.accountMismatch }
        var request = URLRequest(url: project.appending(path: "functions/v1/v2/me"))
        request.setValue(publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + result.access_token, forHTTPHeaderField: "Authorization")
        let profile = try JSONDecoder().decode(Profile.self, from: await data(request))
        guard profile.principal.kind == "owner", profile.principal.subjectUserId == result.user.id,
              profile.workspace.ownerUserId == result.user.id, profile.workspace.id == profile.principal.workspaceId else {
            throw NativeAccountError.response
        }
        let observed = WorkspaceBinding(subject: result.user.id, workspaceId: profile.workspace.id)
        if let binding, binding != observed { throw NativeAccountError.accountMismatch }
        return session(result, binding: observed)
    }

    func refresh(_ old: NativeAccountSession) async throws -> NativeAccountSession {
        guard old.project == project else { throw NativeAccountError.configuration }
        let result = try await tokens(grant: "refresh_token", fields: ["refresh_token": old.refreshToken])
        guard result.user.id == old.binding.subject else { throw NativeAccountError.response }
        return session(result, binding: old.binding)
    }

    private func session(_ tokens: Tokens, binding: WorkspaceBinding) -> NativeAccountSession {
        NativeAccountSession(project: project, binding: binding, accessToken: tokens.access_token,
                             refreshToken: tokens.refresh_token, expiresAt: Date().addingTimeInterval(Double(tokens.expires_in)))
    }
}
