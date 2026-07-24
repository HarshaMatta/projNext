import XCTest
@testable import Next

@MainActor
final class WalkthroughControllerTests: XCTestCase {
    func testFirstReadyWorkspacePresentsWelcomeOnlyOnce() {
        let (defaults, key) = makeDefaults()
        let controller = WalkthroughController(defaults: defaults, completionKey: key)

        controller.presentWhenWorkspaceIsReady()
        controller.presentWhenWorkspaceIsReady()

        XCTAssertTrue(controller.isWelcomePresented)
    }

    func testCompletingStepsPersistsTourCompletion() {
        let (defaults, key) = makeDefaults()
        let controller = WalkthroughController(defaults: defaults, completionKey: key)

        controller.presentWhenWorkspaceIsReady()
        controller.begin()
        XCTAssertEqual(controller.activeStep, .capture)

        controller.complete(.capture)
        XCTAssertEqual(controller.activeStep, .schedule)

        controller.complete(.schedule)
        XCTAssertEqual(controller.activeStep, .ai)

        controller.complete(.ai)
        XCTAssertNil(controller.activeStep)
        XCTAssertTrue(defaults.bool(forKey: key))
    }

    func testReplayDoesNotClearCompletionButPresentsTourAgain() {
        let (defaults, key) = makeDefaults()
        defaults.set(true, forKey: key)
        let controller = WalkthroughController(defaults: defaults, completionKey: key)

        controller.replay()

        XCTAssertTrue(controller.isWelcomePresented)
        XCTAssertTrue(defaults.bool(forKey: key))
    }

    private func makeDefaults() -> (UserDefaults, String) {
        let suiteName = "WalkthroughControllerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }
        return (defaults, "test.walkthrough")
    }
}
