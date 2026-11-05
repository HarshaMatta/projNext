import XCTest

@MainActor final class RepositoryWorkspaceUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    private func launch(_ runID: String, reset: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--next-v2-synthetic-workspace", "--next-v2-synthetic-run-id", runID]
        if reset { app.launchArguments.append("--next-v2-synthetic-reset") }
        app.launch()
        XCTAssertTrue(app.staticTexts["synthetic-workspace"].waitForExistence(timeout: 20))
        return app
    }
    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func section(_ name: String, app: XCUIApplication) { app.segmentedControls.buttons[name].tap() }
    private func reveal(_ element: XCUIElement, app: XCUIApplication) {
        for _ in 0..<8 {
            if element.isHittable { return }
            app.swipeUp()
        }
        for _ in 0..<8 {
            if element.isHittable { return }
            app.swipeDown()
        }
        XCTAssertTrue(element.isHittable)
    }
    func testTaskScheduleAccessibilityAndAddInboxAndProject() {
        let app = launch("ui-display-" + UUID().uuidString, reset: true)
        let a = app.staticTexts["task-title-synthetic:task:a"], b = app.staticTexts["task-title-synthetic:task:b"]
        XCTAssertEqual(a.label, "Synthetic plan")
        XCTAssertEqual(b.label, "Synthetic Inbox task")
        XCTAssertLessThan(a.frame.minY, b.frame.minY, "Equal sort keys use stable IDs")
        XCTAssertEqual(app.staticTexts["task-project-synthetic:task:a"].label, "Synthetic project")
        XCTAssertEqual(app.staticTexts["task-project-synthetic:task:b"].label, "Inbox")
        screenshot("synthetic-tasks")
        section("Schedule", app: app)
        XCTAssertTrue(app.staticTexts["deadline-synthetic:task:a"].label.contains("Deadline date: 2026-11-06 (date only)"))
        XCTAssertTrue(app.staticTexts["deadline-synthetic:task:b"].label.contains("Deadline instant: 2026-11-06T18:00:00Z"))
        XCTAssertTrue(app.staticTexts["session-synthetic:session:resolved"].label.contains("America/New_York"))
        XCTAssertTrue(app.staticTexts["session-synthetic:session:unresolved"].label.contains("No instant inferred"))
        screenshot("synthetic-schedule")
        section("Tasks", app: app)
        app.buttons["add-task"].tap()
        app.textFields["task-editor-title"].tap(); app.textFields["task-editor-title"].typeText("UI Inbox addition")
        app.buttons["task-editor-save"].tap()
        reveal(app.staticTexts["UI Inbox addition"], app: app)
        XCTAssertTrue(app.staticTexts["UI Inbox addition"].exists)
        app.buttons["add-task"].tap()
        app.textFields["task-editor-title"].tap(); app.textFields["task-editor-title"].typeText("UI project addition")
        app.buttons["task-editor-project"].tap()
        app.buttons["Synthetic project"].tap()
        app.buttons["task-editor-save"].tap()
        reveal(app.staticTexts["UI project addition"], app: app)
        XCTAssertTrue(app.staticTexts["UI project addition"].exists)
        section("Outbox", app: app)
        XCTAssertTrue(app.staticTexts["outbox-states"].label.contains("permission_required"))
        let inboxRequest = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "UI Inbox addition", "\"projectId\":null")).firstMatch
        reveal(inboxRequest, app: app); XCTAssertTrue(inboxRequest.exists)
        let projectRequest = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "UI project addition", "\"projectId\":\"synthetic:project\"")).firstMatch
        reveal(projectRequest, app: app); XCTAssertTrue(projectRequest.exists)
        screenshot("synthetic-additions-outbox")
        app.terminate()
    }
    func testPendingExactBytesAndGenuineConflictSurviveTerminateRelaunch() {
        let runID = "ui-restart-" + UUID().uuidString
        var app = launch(runID, reset: true)
        app.buttons["edit-synthetic:task:a"].tap()
        let field = app.textFields["task-editor-title"]
        field.tap()
        field.press(forDuration: 1.2)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        // Keyboard-independent replacement through delete characters retains real user editing.
        if let value = field.value as? String, value != "" {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        field.typeText("UI local draft")
        app.buttons["task-editor-save"].tap()
        XCTAssertTrue(app.staticTexts["task-blocked-synthetic:task:a"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["edit-synthetic:task:a"].isEnabled)
        section("Outbox", app: app)
        let originalBytes = app.staticTexts["outbox-bytes-synthetic:task:a"].label
        XCTAssertTrue(originalBytes.contains("UI local draft"))
        XCTAssertEqual(app.staticTexts["outbox-state-synthetic:task:a"].label, "pending")
        screenshot("synthetic-pending")
        app.terminate()
        app = launch(runID, reset: false)
        XCTAssertEqual(app.staticTexts["task-title-synthetic:task:a"].label, "UI local draft")
        section("Outbox", app: app)
        XCTAssertEqual(app.staticTexts["outbox-bytes-synthetic:task:a"].label, originalBytes)
        XCTAssertEqual(app.staticTexts["outbox-state-synthetic:task:a"].label, "pending")
        let ingest = app.buttons["ingest-synthetic-conflict"]
        reveal(ingest, app: app); ingest.tap()
        let conflict = app.staticTexts["outbox-state-synthetic:task:a"]
        XCTAssertTrue(conflict.waitForExistence(timeout: 10)); XCTAssertEqual(conflict.label, "conflict")
        XCTAssertTrue(app.staticTexts["outbox-error-synthetic:task:a"].label.contains("revision_conflict"))
        screenshot("synthetic-conflict")
        app.terminate()
        app = launch(runID, reset: false)
        XCTAssertEqual(app.staticTexts["task-title-synthetic:task:a"].label, "UI local draft")
        XCTAssertTrue(app.staticTexts["task-blocked-synthetic:task:a"].label.contains("conflict"))
        section("Outbox", app: app)
        XCTAssertEqual(app.staticTexts["outbox-bytes-synthetic:task:a"].label, originalBytes)
        XCTAssertEqual(app.staticTexts["outbox-state-synthetic:task:a"].label, "conflict")
        screenshot("synthetic-reopened-conflict")
        app.terminate()
    }
    func testNormalLaunchUsesLegacyWorkspaceOnDisposableSimulator() {
        let app = XCUIApplication()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["legacy-workspace"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["synthetic-workspace"].exists)
        screenshot("normal-disposable-simulator")
        app.terminate()
    }
    func testInvalidSyntheticConfigurationShowsClosedRoot() {
        let app = XCUIApplication()
        app.launchArguments = ["--next-v2-synthetic-workspace", "--next-v2-synthetic-run-id", "../vault"]
        app.launch()
        XCTAssertTrue(app.staticTexts["synthetic-invalid"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["add-task"].exists)
        screenshot("synthetic-invalid")
        app.terminate()
    }
}
