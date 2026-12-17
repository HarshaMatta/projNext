import Foundation
import NextDomain

public struct PendingProposalDecision: Sendable {
    public let proposalId: DomainID
    public let requestBytes: Data
}

struct ProposalDecisionRequest: Codable {
    let mutationId: DomainID
    let expectedRevision: Int64
    let planId: DomainID
    let payloadSha256: String
    let decision: ProposalDecisionType
}

struct ServerProposal: Decodable {
    let id: DomainID
    let workspaceId: DomainID
    let revision: Int64
    let planId: DomainID
    let payloadSha256: String
    let targetEntityIds: [DomainID]
    let sourceReferenceIds: [DomainID]
    let status: ProposalStatus
    let reviewReasons: [ReviewReason]
    let createdAt: Instant
    let decisionAt: Instant?
    let approvedByUserId: String?
    let reviewedEffects: [JSONObject]?
    let sourceConnectionId: DomainID?

    func record(preserving review: ProposalRecord? = nil) -> ProposalRecord {
        ProposalRecord(id: id, workspaceId: workspaceId, revision: revision, planId: planId, payloadSha256: payloadSha256,
            targetEntityIds: targetEntityIds, reviewedEffects: reviewedEffects ?? review?.reviewedEffects,
            sourceReferenceIds: sourceReferenceIds, sourceConnectionId: sourceConnectionId ?? review?.sourceConnectionId,
            sourceTitle: sourceConnectionId?.rawValue ?? review?.sourceTitle ?? "Owner review", status: status,
            reviewReasons: reviewReasons, createdAt: createdAt, decisionAt: decisionAt, approvedByUserId: approvedByUserId)
    }
}

struct ProposalDecisionReply: Decodable {
    struct Receipt: Decodable {
        let entityId: DomainID
        let mutationId: DomainID
        let workspaceId: DomainID
        let beforeRevision: Int64
        let afterRevision: Int64
        let action: String
    }
    let record: ServerProposal
    let receipt: Receipt
    let effects: [Receipt]
}

extension URLSessionSyncTransport {
    func proposalDecisions(_ pending: PendingProposalDecision, bearerToken: String) async throws -> ProposalDecisionReply {
        let endpoint = baseURL.appending(path: "v2/proposals").appending(path: pending.proposalId.rawValue).appending(path: "decision")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = pending.requestBytes
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await proposalResponse(request, token: bearerToken)
    }

    func ownerReviews(workspaceId: DomainID, bearerToken: String) async throws -> [ProposalRecord] {
        struct Page: Decodable { let items: [ServerProposal]; let nextPageToken: String? }
        var result: [ProposalRecord] = []
        var cursor: String?
        repeat {
            var query = [URLQueryItem(name: "workspaceId", value: workspaceId.rawValue), URLQueryItem(name: "view", value: "owner_review")]
            if let cursor { query.append(URLQueryItem(name: "pageToken", value: cursor)) }
            let request = URLRequest(url: baseURL.appending(path: "v2/proposals").appending(queryItems: query))
            let page: Page = try await proposalResponse(request, token: bearerToken)
            guard page.items.allSatisfy({ $0.workspaceId == workspaceId && $0.reviewedEffects != nil }),
                  page.nextPageToken == nil || (page.nextPageToken == page.items.last?.id.rawValue && page.nextPageToken! > (cursor ?? "")) else {
                throw SyncError.invalidPayload("Invalid proposal review page")
            }
            result += page.items.map { $0.record() }
            cursor = page.nextPageToken
        } while cursor != nil
        return result
    }

    private func proposalResponse<T: Decodable>(_ request: URLRequest, token: String) async throws -> T {
        var request = request
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (bytes, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SyncError.invalidPayload("Missing response") }
        switch http.statusCode {
        case 200: return try JSONDecoder().decode(T.self, from: bytes)
        case 401: throw SyncError.unauthorized
        case 403: throw SyncError.permissionRequired(code: "permission_denied", message: "Proposal access has changed.")
        case 404 where request.httpMethod == "POST" && Self.isMissingResource(bytes):
            throw SyncError.conflict(code: "not_found", message: "This proposal is no longer available.", deletedRevision: nil)
        case 409: throw SyncError.conflict(code: "revision_conflict", message: "This proposal needs a new review.", deletedRevision: nil)
        default: throw SyncError.serverError(statusCode: http.statusCode, message: "Unable to synchronize proposal review.")
        }
    }
}
