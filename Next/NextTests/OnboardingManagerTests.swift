import XCTest
@testable import Next

@MainActor
final class OnboardingManagerTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var key: String!

    override func setUp() {
        super.setUp()
        suiteName = "OnboardingManagerTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        key = "test.onboarding.walkthrough"
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testFirstLaunchPresentsWelcomeOnce() {
        let manager = OnboardingManager(defaults: defaults, completionKey: key)

        XCTAssertFalse(manager.isWelcomePresented)
        manager.presentWhenWorkspaceIsReady()
        XCTAssertTrue(manager.isWelcomePresented)

        manager.presentWhenWorkspaceIsReady()
        XCTAssertTrue(manager.isWelcomePresented)
    }

    func testBeginningWalkthroughStartsAtPhase2Capture() {
        let manager = OnboardingManager(defaults: defaults, completionKey: key)
        manager.presentWhenWorkspaceIsReady()
        manager.begin()

        XCTAssertFalse(manager.isWelcomePresented)
        XCTAssertEqual(manager.currentStep, .captureQuickAdd)
        XCTAssertEqual(manager.currentPhase, .capture)
    }

    func testStepAdvancementAndPrevious() {
        let manager = OnboardingManager(defaults: defaults, completionKey: key)
        manager.begin()

        XCTAssertEqual(manager.currentStep, .captureQuickAdd)
        manager.advance()
        XCTAssertEqual(manager.currentStep, .captureProjectColor)

        manager.previous()
        XCTAssertEqual(manager.currentStep, .captureQuickAdd)
    }

    func testEventNotificationsTriggerAutoAdvancement() {
        let manager = OnboardingManager(defaults: defaults, completionKey: key)
        manager.begin() // currentStep: captureQuickAdd

        manager.notifyTaskCreated(description: "Try Next Walkthrough")
        XCTAssertEqual(manager.currentStep, .captureProjectColor)

        manager.notifyProjectColorChanged()
        XCTAssertEqual(manager.currentStep, .captureTaskCompletion)

        manager.notifyTaskCompleted()
        XCTAssertEqual(manager.currentStep, .captureTaskEditor)

        manager.notifyTaskEdited()
        XCTAssertEqual(manager.currentStep, .scheduleTimelineSpan)

        manager.notifySpanChanged()
        XCTAssertEqual(manager.currentStep, .scheduleUnscheduledRibbon)
    }

    func testReplayAndReset() {
        let manager = OnboardingManager(defaults: defaults, completionKey: key)
        manager.finish()

        XCTAssertTrue(manager.isCompleted)
        XCTAssertTrue(defaults.bool(forKey: key))
        XCTAssertEqual(manager.currentPhase, .completed)

        manager.resetTutorial()
        XCTAssertFalse(manager.isCompleted)
        XCTAssertFalse(defaults.bool(forKey: key))
        XCTAssertEqual(manager.currentStep, .setupFolderLink)
        XCTAssertEqual(manager.currentPhase, .setup)
    }

    func testFivePhasesStepCoverage() {
        let allSteps = OnboardingStep.allCases
        XCTAssertEqual(allSteps.count, 16)

        let setupSteps = allSteps.filter { $0.phase == .setup }
        let captureSteps = allSteps.filter { $0.phase == .capture }
        let scheduleSteps = allSteps.filter { $0.phase == .schedule }
        let aiSteps = allSteps.filter { $0.phase == .ai }
        let reviewSteps = allSteps.filter { $0.phase == .review }

        XCTAssertEqual(setupSteps.count, 2)
        XCTAssertEqual(captureSteps.count, 4)
        XCTAssertEqual(scheduleSteps.count, 4)
        XCTAssertEqual(aiSteps.count, 3)
        XCTAssertEqual(reviewSteps.count, 3)
    }
}
