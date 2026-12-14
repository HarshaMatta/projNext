import Foundation
import NextDomain

public protocol SyncTransport: Sendable {
    /// Signed cursors are scoped to this exact set. Nil denotes an unscoped transport.
    var requestedCoverage: Set<EntityKind>? { get }
    func pushMutation(_ requestBytes: Data, bearerToken: String) async throws -> Result<MutationReceipt, SyncError>
    func fetchChanges(workspaceId: DomainID, cursor: String, limit: Int?, bearerToken: String) async throws -> Result<ChangesPage, SyncError>
    func fetchSnapshot(workspaceId: DomainID, pageToken: String?, limit: Int?, bearerToken: String) async throws -> Result<SnapshotPage, SyncError>
}

public extension SyncTransport {
    var requestedCoverage: Set<EntityKind>? { nil }
}

public final class URLSessionSyncTransport: SyncTransport {
    public var requestedCoverage: Set<EntityKind>? { entityTypes }
    let baseURL: URL
    let session: URLSession
    public let entityTypes: Set<EntityKind>

    public init(baseURL: URL, session: URLSession = .shared, entityTypes: Set<EntityKind> = [.task]) {
        self.entityTypes = entityTypes
        self.baseURL = baseURL
        self.session = session
    }

    public func pushMutation(_ requestBytes: Data, bearerToken: String) async throws -> Result<MutationReceipt, SyncError> {
        let endpoint = baseURL.appendingPathComponent("v2/sync/push")
        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        if entityTypes != [.task] { urlRequest.setValue("2", forHTTPHeaderField: "X-Next-Sync-Version") }
        urlRequest.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")

        urlRequest.httpBody = requestBytes

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch {
            return .failure(.networkUnavailable(error.localizedDescription))
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            return .failure(.serverError(statusCode: 0, message: "Non-HTTP response"))
        }

        switch httpResponse.statusCode {
        case 200...299:
            do {
                let receipt = try JSONDecoder().decode(MutationReceipt.self, from: data)
                return .success(receipt)
            } catch {
                return .failure(.invalidPayload("Failed to decode receipt: \(error)"))
            }
        case 401:
            return .failure(.unauthorized)
        case 403:
            let msg = String(data: data, encoding: .utf8) ?? "Permission required"
            return .failure(.permissionRequired(code: "permission_denied", message: msg))
        case 409:
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let code = json["code"] as? String ?? "conflict"
            let message = json["message"] as? String ?? "Revision or idempotency conflict"
            let deletedRevision = json["deletedRevision"] as? Int64
            return .failure(.conflict(code: code, message: message, deletedRevision: deletedRevision))
        case 429:
            return .failure(.rateLimited)
        default:
            let message = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            return .failure(.serverError(statusCode: httpResponse.statusCode, message: message))
        }
    }

    public func fetchChanges(workspaceId: DomainID, cursor: String, limit: Int?, bearerToken: String) async throws -> Result<ChangesPage, SyncError> {
        var components = URLComponents(url: baseURL.appendingPathComponent("v2/changes"), resolvingAgainstBaseURL: false)!
        var queryItems = [
            URLQueryItem(name: "workspaceId", value: workspaceId.rawValue),
            URLQueryItem(name: "cursor", value: cursor)
        ]
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        if entityTypes != [.task] { queryItems.append(URLQueryItem(name: "entityTypes", value: entityTypes.map(\.rawValue).sorted().joined(separator: ","))) }
        components.queryItems = queryItems

        guard let url = components.url else {
            return .failure(.invalidPayload("Invalid URL components"))
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch {
            return .failure(.networkUnavailable(error.localizedDescription))
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            return .failure(.serverError(statusCode: 0, message: "Non-HTTP response"))
        }

        switch httpResponse.statusCode {
        case 200...299:
            do {
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let nextCursor = json["nextCursor"] as? String,
                      let hasMore = json["hasMore"] as? Bool,
                      let rawChanges = json["changes"] as? [[String: Any]] else {
                    return .failure(.invalidPayload("Malformed changes response payload"))
                }

                let changes = try rawChanges.map { item in
                    let json = try JSONDecoder().decode(JSONObject.self, from: JSONSerialization.data(withJSONObject: item))
                    return try ChangeEvent(json: json)
                }

                return .success(ChangesPage(changes: changes, nextCursor: nextCursor, hasMore: hasMore))
            } catch {
                return .failure(.invalidPayload("Failed to decode changes: \(error)"))
            }
        case 401:
            return .failure(.unauthorized)
        case 403:
            return .failure(.permissionRequired(code: "permission_denied", message: "Forbidden"))
        case 410:
            return .failure(.cursorExpired)
        case 429:
            return .failure(.rateLimited)
        default:
            let message = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            return .failure(.serverError(statusCode: httpResponse.statusCode, message: message))
        }
    }

    public func fetchSnapshot(workspaceId: DomainID, pageToken: String?, limit: Int?, bearerToken: String) async throws -> Result<SnapshotPage, SyncError> {
        var components = URLComponents(url: baseURL.appendingPathComponent("v2/snapshot"), resolvingAgainstBaseURL: false)!
        var queryItems = [URLQueryItem(name: "workspaceId", value: workspaceId.rawValue)]
        if let pageToken {
            queryItems.append(URLQueryItem(name: "pageToken", value: pageToken))
        }
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        if entityTypes != [.task] { queryItems.append(URLQueryItem(name: "entityTypes", value: entityTypes.map(\.rawValue).sorted().joined(separator: ","))) }
        components.queryItems = queryItems

        guard let url = components.url else {
            return .failure(.invalidPayload("Invalid URL components"))
        }

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch {
            return .failure(.networkUnavailable(error.localizedDescription))
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            return .failure(.serverError(statusCode: 0, message: "Non-HTTP response"))
        }

        switch httpResponse.statusCode {
        case 200...299:
            do {
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let rawRecords = json["records"] as? [[String: Any]] else {
                    return .failure(.invalidPayload("Malformed snapshot response payload"))
                }
                var coverage: Set<EntityKind> = [.task]
                if let declaration = json["coverage"] {
                    guard let object = declaration as? [String: Any], let types = object["entityTypes"] as? [String],
                          !types.isEmpty, Set(types).count == types.count else {
                        return .failure(.invalidPayload("Invalid snapshot coverage"))
                    }
                    let parsed = types.compactMap(EntityKind.init(rawValue:))
                    guard parsed.count == types.count else { return .failure(.invalidPayload("Unsupported snapshot coverage")) }
                    coverage = Set(parsed)
                }
                guard coverage.isSubset(of: entityTypes) else { return .failure(.invalidPayload("Unrequested snapshot coverage")) }
                let nextPageToken = json["nextPageToken"] as? String
                let resumeCursor = json["resumeCursor"] as? String

                var records: [DomainRecord] = []
                for recordDict in rawRecords {
                    let recordJson = try JSONDecoder().decode(JSONObject.self, from: JSONSerialization.data(withJSONObject: recordDict))
                    let domainRecord = try DomainRecord(json: recordJson)
                    records.append(domainRecord)
                }

                return .success(SnapshotPage(records: records, nextPageToken: nextPageToken, resumeCursor: resumeCursor, coverage: coverage, snapshotId: json["snapshotId"] as? String))
            } catch {
                return .failure(.invalidPayload("Failed to decode snapshot records: \(error)"))
            }
        case 401:
            return .failure(.unauthorized)
        case 403:
            return .failure(.permissionRequired(code: "permission_denied", message: "Forbidden"))
        case 429:
            return .failure(.rateLimited)
        default:
            let message = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            return .failure(.serverError(statusCode: httpResponse.statusCode, message: message))
        }
    }
}
