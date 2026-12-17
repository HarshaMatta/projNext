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
    private let projectPlanning: Bool
    private static let planningHeader = "X-Next-Content-Version"

    public init(baseURL: URL, session: URLSession = .shared, entityTypes: Set<EntityKind> = [.task], projectPlanning: Bool = false) {
        self.entityTypes = entityTypes
        self.projectPlanning = projectPlanning && entityTypes == [.task, .project, .workSession]
        self.baseURL = baseURL
        self.session = session
    }

    public func pushMutation(_ requestBytes: Data, bearerToken: String) async throws -> Result<MutationReceipt, SyncError> {
        let endpoint = baseURL.appendingPathComponent("v2/sync/push")
        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        if entityTypes != [.task] { urlRequest.setValue("2", forHTTPHeaderField: "X-Next-Sync-Version") }
        if projectPlanning { urlRequest.setValue("1", forHTTPHeaderField: Self.planningHeader) }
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
                let original = try JSONDecoder().decode(MutationRequest.self, from: requestBytes)
                if original.data?["planning"] != nil {
                    guard httpResponse.value(forHTTPHeaderField: Self.planningHeader) == "1",
                          let changes = receipt.canonicalChanges,
                          try changes.map({ try ChangeEvent(json: $0) }).contains(where: {
                              $0.record.metadata.id == original.entityId && Self.hasPlanningContent($0.record)
                          }) else { return .failure(.invalidPayload("Missing project planning acknowledgment")) }
                }
                return .success(receipt)
            } catch {
                return .failure(.invalidPayload("Failed to decode receipt: \(error)"))
            }
        case 401:
            return .failure(.unauthorized)
        case 403:
            // Gateway diagnostics can contain private data. Only persist local copy.
            return .failure(.permissionRequired(code: "permission_denied", message: "Check access before retrying."))
        case 404 where Self.isMissingResource(data):
            return .failure(.conflict(code: "not_found", message: "This record is no longer available.", deletedRevision: nil))
        case 409:
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            let known = ["revision_conflict", "idempotency_conflict", "entity_deleted", "identity_collision"]
            let code = (json["code"] as? String).flatMap { known.contains($0) ? $0 : nil } ?? "conflict"
            let message = "A saved change needs review."
            let deletedRevision = json["deletedRevision"] as? Int64
            return .failure(.conflict(code: code, message: message, deletedRevision: deletedRevision))
        case 429:
            return .failure(.rateLimited)
        default:
            return .failure(.serverError(statusCode: httpResponse.statusCode, message: "HTTP \(httpResponse.statusCode)"))
        }
    }

    static func isMissingResource(_ data: Data) -> Bool {
        // Unknown routes share the not_found code. Only the gateway's explicit
        // terminal resource failures can retire a retry.
        struct Failure: Decodable {
            let code: String
            let retryable: Bool
            let message: String
            let entityId: String?
        }
        guard let failure = try? JSONDecoder().decode(Failure.self, from: data),
              failure.code == "not_found", !failure.retryable else { return false }
        return failure.message == "Resource unavailable" || failure.entityId?.isEmpty == false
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
        if projectPlanning { urlRequest.setValue("1", forHTTPHeaderField: Self.planningHeader) }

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

                if httpResponse.value(forHTTPHeaderField: Self.planningHeader) == "1",
                   !changes.allSatisfy({ Self.hasPlanningContent($0.record) }) {
                    return .failure(.cursorExpired)
                }
                return .success(ChangesPage(changes: changes, nextCursor: nextCursor, hasMore: hasMore))
            } catch {
                return .failure(.invalidPayload("Failed to decode changes: \(error)"))
            }
        case 401:
            return .failure(.unauthorized)
        case 403:
            return .failure(.permissionRequired(code: "permission_denied", message: "Forbidden"))
        case 400:
            struct RejectedCursor: Decodable {
                let code: String
                let snapshotRequired: Bool
                let retryable: Bool
            }
            if let rejection = try? JSONDecoder().decode(RejectedCursor.self, from: data),
               rejection.code == "invalid_request", rejection.snapshotRequired, !rejection.retryable {
                return .failure(.cursorExpired)
            }
            return .failure(.serverError(statusCode: 400, message: "HTTP 400"))
        case 410:
            return .failure(.cursorExpired)
        case 429:
            return .failure(.rateLimited)
        default:
            return .failure(.serverError(statusCode: httpResponse.statusCode, message: "HTTP \(httpResponse.statusCode)"))
        }
    }

    private static func hasPlanningContent(_ record: DomainRecord) -> Bool {
        switch record {
        case let .task(task): task.content.planning != nil
        case let .project(project): project.content.planning != nil
        case .session: true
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
        if projectPlanning { urlRequest.setValue("1", forHTTPHeaderField: Self.planningHeader) }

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

                if httpResponse.value(forHTTPHeaderField: Self.planningHeader) == "1",
                   !records.allSatisfy(Self.hasPlanningContent) {
                    return .failure(.invalidPayload("Incomplete project planning snapshot"))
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
            return .failure(.serverError(statusCode: httpResponse.statusCode, message: "HTTP \(httpResponse.statusCode)"))
        }
    }
}
