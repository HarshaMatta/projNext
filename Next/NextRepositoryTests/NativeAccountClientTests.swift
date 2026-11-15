import Foundation
import XCTest
@testable import Next

@MainActor final class NativeAccountClientTests: XCTestCase {
    func testSignInVerifiesWorkspaceAndRefreshCannotChangeAccounts() async throws {
        let owner = UUID()
        let origin = URL(string: "https://disposable.invalid")!
        var calls: [URLRequest] = []
        var tokenOwner = owner
        var profileOwner = owner
        let client = NativeAccountClient(project: origin, publishableKey: "public-fixture") { request in
            calls.append(request)
            XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "public-fixture")
            switch request.url?.path {
            case "/auth/v1/token":
                let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
                if request.url?.query == "grant_type=id_token" {
                    XCTAssertEqual(body, ["provider": "apple", "id_token": "apple-fixture", "nonce": "nonce"])
                } else {
                    XCTAssertEqual(request.url?.query, "grant_type=refresh_token")
                    XCTAssertEqual(body, ["refresh_token": "refresh-fixture"])
                }
                return try JSONSerialization.data(withJSONObject: [
                    "user": ["id": tokenOwner.uuidString], "access_token": "access-fixture",
                    "refresh_token": "refresh-fixture", "expires_in": 300
                ])
            case "/functions/v1/v2/me":
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer access-fixture")
                return try JSONSerialization.data(withJSONObject: [
                    "principal": ["kind": "owner", "subjectUserId": owner.uuidString, "workspaceId": "inbox"],
                    "workspace": ["id": "inbox", "ownerUserId": profileOwner.uuidString]
                ])
            default: throw URLError(.unsupportedURL)
            }
        }
        let session = try await client.signIn(idToken: "apple-fixture", nonce: "nonce")
        XCTAssertEqual(session.binding.subject, owner)
        let renewed = try await client.refresh(session)
        XCTAssertEqual(renewed.binding, session.binding)
        tokenOwner = UUID()
        do {
            _ = try await client.refresh(session)
            XCTFail("A rotated session for another account must be refused")
        } catch NativeAccountError.response {}
        tokenOwner = owner
        profileOwner = UUID()
        do {
            _ = try await client.signIn(idToken: "apple-fixture", nonce: "nonce")
            XCTFail("A mismatched gateway workspace must be refused")
        } catch NativeAccountError.response {}
        XCTAssertEqual(calls.count, 6)
    }
}
