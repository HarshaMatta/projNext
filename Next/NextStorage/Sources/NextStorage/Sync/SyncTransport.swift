import Foundation
import NextDomain

public protocol SyncTransport: Sendable {
    func pushMutation(_ requestBytes: Data, bearerToken: String) async throws -> Result<MutationReceipt, SyncError>
    func fetchChanges(workspaceId: DomainID, cursor: String, limit: Int?, bearerToken: String) async throws -> Result<ChangesPage, SyncError>
    func fetchSnapshot(workspaceId: DomainID, pageToken: String?, limit: Int?, bearerToken: String) async throws -> Result<SnapshotPage, SyncError>
}

public final class URLSessionSyncTransport: SyncTransport {
    private let baseURL: URL
    private let session: URLSession

    public init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    public func pushMutation(_ requestBytes: Data, bearerToken: String) async throws -> Result<MutationReceipt, SyncError> {
        let endpoint = baseURL.appendingPathComponent("v2/sync/push")
        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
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

                var changes: [ChangeEvent] = []
                for item in rawChanges {
                    guard let seq = item["sequence"] as? Int64 ?? (item["sequence"] as? Int).map(Int64.init),
                          let entStr = item["entityId"] as? String,
                          let entityId = DomainID(rawValue: entStr),
                          let kindStr = item["kind"] as? String,
                          let kind = ChangeEventKind(rawValue: kindStr),
                          let recordDict = item["record"] as? [String: Any] else {
                        return .failure(.invalidPayload("Malformed change event in feed"))
                    }
                    let recordJson = try JSONDecoder().decode(JSONObject.self, from: JSONSerialization.data(withJSONObject: recordDict))
                    let domainRecord = try DomainRecord(json: recordJson)
                    changes.append(ChangeEvent(sequence: seq, entityId: entityId, kind: kind, record: domainRecord))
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
                // Earlier task-only snapshot responses omitted the coverage declaration.
                if let coverage = json["coverage"] {
                    guard let object = coverage as? [String: Any], object["entityTypes"] as? [String] == ["task"] else {
                        return .failure(.invalidPayload("Unsupported snapshot coverage"))
                    }
                }
                let nextPageToken = json["nextPageToken"] as? String
                let resumeCursor = json["resumeCursor"] as? String

                var records: [DomainRecord] = []
                for recordDict in rawRecords {
                    let recordJson = try JSONDecoder().decode(JSONObject.self, from: JSONSerialization.data(withJSONObject: recordDict))
                    let domainRecord = try DomainRecord(json: recordJson)
                    records.append(domainRecord)
                }

                return .success(SnapshotPage(records: records, nextPageToken: nextPageToken, resumeCursor: resumeCursor))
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
