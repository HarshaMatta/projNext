import XCTest

final class NextLaunchStateUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testUnlinkedStateShowsOnboarding() {
        launch(state: "unlinked")
        XCTAssertTrue(app.buttons["Choose workspace folder"].waitForExistence(timeout: 8))
        attachScreenshot(named: "unlinked")
    }

    func testPopulatedStateNavigatesEveryPrimaryWorkspace() {
        launch(state: "populated")
        XCTAssertTrue(app.descendants(matching: .any)["todo.workspace"].waitForExistence(timeout: 8))

        openSidebarDestination("dashboard")
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.workspace"].waitForExistence(timeout: 4))
        attachScreenshot(named: "dashboard-populated")

        openSidebarDestination("todo")
        XCTAssertTrue(app.descendants(matching: .any)["todo.workspace"].waitForExistence(timeout: 4))
        attachScreenshot(named: "todo-populated")

        openSidebarDestination("schedule")
        XCTAssertTrue(app.descendants(matching: .any)["schedule.workspace"].waitForExistence(timeout: 4))
        attachScreenshot(named: "schedule-populated")

        openSidebarDestination("ai")
        XCTAssertTrue(app.descendants(matching: .any)["ai.header"].waitForExistence(timeout: 4))
        attachScreenshot(named: "ai-unconfigured")
    }

    func testScheduleFixtureShowsReadableTimeline() {
        launch(state: "schedule")
        openSidebarDestination("schedule")
        XCTAssertTrue(app.staticTexts["Morning planning"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Overlapping review"].exists)
        attachScreenshot(named: "schedule-overlap")
    }

    func testProjectSidebarFiltersTodo() {
        launch(state: "populated")
        let project = app.descendants(matching: .any)["workspace.sidebar.project.Launch Review"]
        XCTAssertTrue(project.waitForExistence(timeout: 8))
        project.click()
        XCTAssertTrue(app.descendants(matching: .any)["todo.projectFilter"].waitForExistence(timeout: 4))
        attachScreenshot(named: "todo-project-filter")
    }

    func testEmptyStateIsLaunchReady() {
        launch(state: "empty", tab: "todo")
        XCTAssertTrue(app.staticTexts["No tasks found."].waitForExistence(timeout: 8))
        attachScreenshot(named: "todo-empty")
    }

    func testWarningStateIsLaunchReady() {
        launch(state: "warnings", tab: "todo")
        XCTAssertTrue(app.staticTexts["Malformed launch task"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Invalid planning metadata"].exists)
        attachScreenshot(named: "todo-warnings")
    }

    func testTaskRowSelectionAndCompletionAreInteractive() {
        launch(state: "populated", tab: "todo")

        let row = app.descendants(matching: .any)["todo.task.20000000-0000-4000-8000-000000000001"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.click()
        XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 4))

        let checkbox = app.buttons["todo.task.checkbox.20000000-0000-4000-8000-000000000001"]
        XCTAssertTrue(checkbox.waitForExistence(timeout: 4))
        checkbox.click()
        XCTAssertTrue(checkbox.waitForNonExistence(timeout: 4))
    }

    func testUnavailableAIShowsConnectionAssistantInsteadOfInertPrompts() {
        launch(state: "populated")
        openSidebarDestination("ai")

        XCTAssertTrue(app.staticTexts["Connect AI"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["ai.landing.Plan my day"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["ai.setup.apiKey"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.descendants(matching: .any)["ai.setup.connect"].isEnabled)
    }

    func testAnimatedInspectorLayoutStress() throws {
        guard ProcessInfo.processInfo.environment["NEXT_RUN_LAYOUT_STRESS"] == "1" else {
            throw XCTSkip("Long-running layout stress is opt-in: NEXT_RUN_LAYOUT_STRESS=1")
        }
        executionTimeAllowance = 1_800
        launch(state: "populated", animations: true, aiAvailable: true)
        let window = app.windows.firstMatch
        for cycle in 0..<100 {
            for destination in ["dashboard", "todo", "schedule", "ai", "todo"] {
                openSidebarDestination(destination)
                XCTAssertTrue(window.exists, "Window disappeared in cycle \(cycle), \(destination)")
            }
            let toggle = app.buttons["workspace.inspector.toggle"]
            XCTAssertTrue(toggle.exists || toggle.waitForExistence(timeout: 4))
            toggle.click()
            toggle.click()
            // Drag the actual window edge across the adaptive-layout threshold.
            for width: CGFloat in [1_000, 1_200] {
                let origin = window.coordinate(withNormalizedOffset: .zero)
                let edge = origin.withOffset(CGVector(dx: window.frame.width - 2, dy: window.frame.height / 2))
                edge.press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: width - 2, dy: window.frame.height / 2)))
                XCTAssertEqual(window.frame.width, width, accuracy: 30, "Resize did not cross the layout threshold")
            }
            XCTAssertEqual(app.state, .runningForeground, "App stopped in cycle \(cycle)")
        }
        attachScreenshot(named: "animated-inspector-100-cycles")
    }

    private func launch(state: String, tab: String? = nil, animations: Bool = false, aiAvailable: Bool = false) {
        app.launchArguments = ["--qa-state", state, aiAvailable ? "--qa-ai-available" : "--qa-ai-unavailable"]
        if !animations { app.launchArguments.append("--qa-disable-animations") }
        if let tab {
            app.launchArguments += ["--qa-tab", tab]
        }
        app.launch()
        app.activate()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 8), "Next must launch a visible main window")
    }

    private func openSidebarDestination(_ destination: String) {
        let item = app.descendants(matching: .any)["workspace.sidebar.\(destination)"]
        if !item.exists {
            let sidebarToggle = app.buttons.matching(identifier: "Toggle Sidebar").firstMatch
            if sidebarToggle.exists { sidebarToggle.click() }
        }
        XCTAssertTrue(item.exists || item.waitForExistence(timeout: 4), "Missing sidebar destination: \(destination)")
        item.click()
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
