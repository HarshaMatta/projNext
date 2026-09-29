import XCTest
@testable import Next

@MainActor
final class AIConnectionCoordinatorTests: XCTestCase {
    func testFailedValidationDoesNotPersistKeyOrMode() async {
        var storedKey: String?
        var storedMode: AIPrivacyMode?
        let coordinator = AIConnectionCoordinator(
            selectedProvider: .openAI,
            eligibility: { false },
            executionMode: { .unavailable },
            validator: { _, _ in
                throw NSError(domain: "AIConnectionTests", code: 401, userInfo: [NSLocalizedDescriptionKey: "Key rejected"])
            },
            storeKey: { key, _ in storedKey = key },
            deleteKey: { _ in },
            setPrivacyMode: { storedMode = $0 }
        )

        coordinator.prepare()
        await coordinator.connect(apiKey: "invalid")

        XCTAssertNil(storedKey)
        XCTAssertNil(storedMode)
        XCTAssertEqual(coordinator.state, .failed(.openAI, "Key rejected"))
    }

    func testSuccessfulValidationPersistsKeyAndModeAtomically() async {
        var storedKey: String?
        var storedMode: AIPrivacyMode?
        let coordinator = AIConnectionCoordinator(
            selectedProvider: .gemini,
            eligibility: { false },
            executionMode: { .unavailable },
            validator: { _, _ in },
            storeKey: { key, _ in storedKey = key },
            deleteKey: { _ in },
            setPrivacyMode: { storedMode = $0 }
        )

        coordinator.prepare()
        await coordinator.connect(apiKey: "  valid-key  ")

        XCTAssertEqual(storedKey, "valid-key")
        XCTAssertEqual(storedMode, .byok(.gemini))
        XCTAssertEqual(coordinator.state, .connected(.provider(.gemini)))
    }

    func testAppleIntelligenceBecomesPrimaryWhenEligible() {
        var storedMode: AIPrivacyMode?
        let coordinator = AIConnectionCoordinator(
            eligibility: { true },
            executionMode: { .unavailable },
            validator: { _, _ in },
            storeKey: { _, _ in },
            deleteKey: { _ in },
            setPrivacyMode: { storedMode = $0 }
        )

        coordinator.prepare()
        XCTAssertEqual(coordinator.state, .notConfigured)
        XCTAssertTrue(coordinator.isAppleIntelligenceAvailable)

        coordinator.useAppleIntelligence()
        XCTAssertEqual(storedMode, .localOnly)
        XCTAssertEqual(coordinator.state, .connected(.appleIntelligence))
    }
}

final class DesktopTaskSelectionTests: XCTestCase {
    func testSingleSelectionReplacesExistingSelection() {
        XCTAssertEqual(
            DesktopTaskSelection.updated(current: ["one", "two"], selecting: "three", extending: false),
            ["three"]
        )
    }

    func testExtendedSelectionTogglesMembership() {
        let added = DesktopTaskSelection.updated(current: ["one"], selecting: "two", extending: true)
        XCTAssertEqual(added, ["one", "two"])
        XCTAssertEqual(
            DesktopTaskSelection.updated(current: added, selecting: "one", extending: true),
            ["two"]
        )
    }
}
