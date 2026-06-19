import XCTest
@testable import Next

final class KeychainServiceTests: XCTestCase {
    func testStoreRetrieveAndOverwriteAPIKey() throws {
        let provider = makeTestProvider()
        defer { KeychainService.delete(for: provider) }

        try KeychainService.store(apiKey: "fake-key-1", for: provider)
        XCTAssertEqual(try KeychainService.retrieve(for: provider), "fake-key-1")

        try KeychainService.store(apiKey: "fake-key-2", for: provider)
        let retrievedKey = try KeychainService.retrieve(for: provider)

        XCTAssertEqual(retrievedKey, "fake-key-2")
        XCTAssertNotEqual(retrievedKey, "fake-key-1")
    }

    func testRetrieveThrowsWhenNoKeyHasBeenStored() {
        let provider = makeTestProvider()
        defer { KeychainService.delete(for: provider) }

        XCTAssertThrowsError(try KeychainService.retrieve(for: provider)) { error in
            XCTAssertEqual(error as? KeychainService.KeychainError, .retrieveFailed(errSecItemNotFound))
        }
    }

    private func makeTestProvider() -> ExternalProvider {
        .testOnly(account: UUID().uuidString)
    }
}
