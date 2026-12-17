import XCTest

@MainActor final class RepositoryWorkspaceUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    private func launch(_ runID: String, reset: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--next-v2-synthetic-workspace", "--next-v2-synthetic-run-id", runID]
        if reset { app.launchArguments.append("--next-v2-synthetic-reset") }
        app.launch()
        XCTAssertTrue(app.staticTexts["synthetic-workspace"].waitForExistence(timeout: 20))
        section("Lists", app: app)
        return app
    }
    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func usesSplitShell(_ app: XCUIApplication) -> Bool {
        !app.buttons["dock-lists"].exists
    }
    private func dismissOverlaySheets(_ app: XCUIApplication) {
        let allDaysDone = app.buttons["all-days-done"]
        if allDaysDone.exists && allDaysDone.isHittable {
            allDaysDone.tap()
            _ = allDaysDone.waitForExistence(timeout: 0.2)
        }
        let closeSettings = app.buttons["Close settings"]
        if closeSettings.exists && closeSettings.isHittable {
            closeSettings.tap()
        }
    }
    private func ensureSidebarVisible(_ app: XCUIApplication) {
        guard usesSplitShell(app) else { return }
        if !app.buttons["sidebar-lists"].isHittable {
            let toggle = app.buttons["ToggleSidebar"].firstMatch
            if toggle.exists && toggle.isHittable { toggle.tap() }
        }
    }
    private func section(_ name: String, app: XCUIApplication) {
        dismissOverlaySheets(app)
        switch name {
        case "Today", "Week", "Lists":
            if usesSplitShell(app) {
                ensureSidebarVisible(app)
                let button = app.buttons["sidebar-" + name.lowercased()]
                XCTAssertTrue(button.waitForExistence(timeout: 10))
                button.tap()
            } else {
                let button = app.buttons["dock-" + name.lowercased()]
                XCTAssertTrue(button.waitForExistence(timeout: 10))
                button.tap()
            }
        case "Review":
            if usesSplitShell(app) {
                ensureSidebarVisible(app)
                app.buttons["sidebar-review"].tap()
            } else {
                app.buttons["header-review-button"].tap()
            }
        case "All days":
            section("Week", app: app)
            let menu = app.buttons["week-options-menu"]
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            menu.tap()
            let item = app.buttons["week-open-all-days"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10))
            item.tap()
            XCTAssertTrue(app.buttons["session-add"].waitForExistence(timeout: 10))
        case "Outbox", "Import":
            if usesSplitShell(app) {
                ensureSidebarVisible(app)
                app.buttons["sidebar-settings"].tap()
            } else {
                app.buttons["header-settings-button"].tap()
            }
            let targetID = name == "Outbox" ? "settings-sync-diagnostics" : "settings-legacy-import"
            let link = app.buttons[targetID].firstMatch
            reveal(link, app: app)
            link.tap()
        default:
            XCTFail("Unknown section \(name)")
        }
    }
    private func reveal(_ element: XCUIElement, app: XCUIApplication) {
        let surface = app.collectionViews.allElementsBoundByIndex.last(where: { $0.exists && $0.frame.height > 120 })
            ?? app.scrollViews.allElementsBoundByIndex.last(where: { $0.exists && $0.frame.height > 120 })
            ?? app
        for _ in 0..<10 {
            if element.exists && element.isHittable { return }
            surface.swipeUp()
        }
        for _ in 0..<10 {
            if element.exists && element.isHittable { return }
            surface.swipeDown()
        }
        if !element.isHittable {
            screenshot("missing-control")
            let tree = XCTAttachment(string: app.debugDescription); tree.name = "missing-control-AX"; tree.lifetime = .keepAlways; add(tree)
        }
        XCTAssertTrue(element.isHittable)
    }
    private func saveEditor(_ app: XCUIApplication) {
        let save = app.buttons["task-editor-save"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: save)], timeout: 10), .completed)
        save.tap()
        let closed = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.textFields["task-editor-title"])], timeout: 10)
        if closed != .completed { screenshot("save-error"); let a = XCTAttachment(string: app.debugDescription); a.name = "save-error-AX"; a.lifetime = .keepAlways; add(a) }
        XCTAssertEqual(closed, .completed)
    }
    func testPlannerSectionsKeepCaptureAndWeeklyPreviewAccessible() {
        let app = launch("ui-week-" + UUID().uuidString, reset: true)
        section("Today", app: app)
        XCTAssertTrue(app.buttons["add-task"].waitForExistence(timeout: 5))
        let quickPlanID = usesSplitShell(app) ? "sidebar-quick-plan" : "header-quick-plan-button"
        if usesSplitShell(app) { ensureSidebarVisible(app) }
        XCTAssertTrue(app.buttons[quickPlanID].exists)
        app.buttons[quickPlanID].tap()
        XCTAssertTrue(app.staticTexts["Quick Plan"].waitForExistence(timeout: 5))
        app.buttons["Close"].tap()

        section("Week", app: app)
        XCTAssertTrue(app.buttons["add-task"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["week-unscheduled-button"].exists)
        app.buttons["week-unscheduled-button"].tap()
        XCTAssertTrue(app.buttons["unscheduled-close"].waitForExistence(timeout: 5))
        app.buttons["unscheduled-close"].tap()
        app.buttons["week-options-menu"].tap()
        app.buttons["week-open-make-time"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Seven days"].waitForExistence(timeout: 5))
        app.buttons["make-time-close"].tap()

        section("Lists", app: app)
        XCTAssertTrue(app.staticTexts["task-title-synthetic:task:a"].waitForExistence(timeout: 5))
    }
    func testTaskScheduleAccessibilityAndAddInboxAndProject() {
        let app = launch("ui-display-" + UUID().uuidString, reset: true)
        let a = app.staticTexts["task-title-synthetic:task:a"], b = app.staticTexts["task-title-synthetic:task:b"]
        XCTAssertEqual(a.label, "Synthetic plan")
        XCTAssertEqual(b.label, "Synthetic Inbox task")
        XCTAssertGreaterThan(a.frame.minY, b.frame.minY, "Inbox precedes project groups; identity is stable within each group")
        app.buttons["workspace-search-button"].tap()
        let search = app.textFields["workspace-task-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Synthetic")
        XCTAssertTrue(app.staticTexts["task-project-synthetic:task:a"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["task-project-synthetic:task:a"].label, "Synthetic project")
        XCTAssertEqual(app.staticTexts["task-project-synthetic:task:b"].label, "Inbox")
        app.buttons["Clear"].tap()
        screenshot("synthetic-tasks")
        section("All days", app: app)
        let deadA = app.staticTexts["deadline-synthetic:task:a"]
        reveal(deadA, app: app)
        XCTAssertTrue(deadA.label.contains("Synthetic plan · Due 2026-11-06"))
        let deadB = app.staticTexts["deadline-synthetic:task:b"]
        reveal(deadB, app: app)
        XCTAssertTrue(deadB.label.contains("Synthetic Inbox task · Due "))
        let resolved = app.buttons["session-open-synthetic:session:resolved"]
        let unresolved = app.buttons["session-open-synthetic:session:unresolved"]
        reveal(resolved, app: app)
        XCTAssertTrue(resolved.label.contains("America/New_York"))
        reveal(unresolved, app: app)
        XCTAssertTrue(unresolved.label.contains("No instant inferred"))
        screenshot("synthetic-schedule")
        section("Lists", app: app)
        app.buttons["add-task"].tap()
        app.textFields["task-editor-title"].tap(); app.textFields["task-editor-title"].typeText("UI Inbox addition")
        XCTAssertEqual(app.textFields["task-editor-title"].value as? String, "UI Inbox addition")
        let save = app.buttons["task-editor-save"]
        let actionable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [actionable], timeout: 10), .completed)
        save.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
        let dismissal = XCTWaiter.wait(for: [dismissed], timeout: 10)
        if dismissal != .completed {
            screenshot("capture-save-not-dismissed")
            let tree = XCTAttachment(string: app.debugDescription); tree.name = "capture-save-AX"; tree.lifetime = .keepAlways; add(tree)
        }
        XCTAssertEqual(dismissal, .completed, "Editor error: \(app.staticTexts["editor-error"].exists ? app.staticTexts["editor-error"].label : "none")")
        let inboxCreated = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "UI Inbox addition")).firstMatch
        reveal(inboxCreated, app: app)
        XCTAssertTrue(inboxCreated.exists)
        app.buttons["add-task"].tap()
        app.textFields["task-editor-title"].tap(); app.textFields["task-editor-title"].typeText("UI project addition")
        app.buttons["task-editor-project"].tap()
        let projectChoices = app.buttons.matching(NSPredicate(format: "label == %@", "Synthetic project"))
        let projectChoice = projectChoices.element(boundBy: max(0, projectChoices.count - 1))
        XCTAssertTrue(projectChoice.waitForExistence(timeout: 5))
        projectChoice.tap()
        saveEditor(app)
        let projectCreated = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "UI project addition")).firstMatch
        reveal(projectCreated, app: app)
        XCTAssertTrue(projectCreated.exists)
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
        let saveButton = app.buttons["task-editor-save"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: saveButton)], timeout: 10), .completed)
        saveButton.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.textFields["task-editor-title"])], timeout: 10), .completed)
        XCTAssertTrue(app.staticTexts["task-blocked-synthetic:task:a"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["edit-synthetic:task:a"].isEnabled, "Pending content remains inspectable in a read-only editor")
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
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "conflict"), object: conflict)], timeout: 10), .completed)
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
    func testImportPreviewPartialApplyTerminateResumeReconcileAndRollback() {
        let runID = "ui-import-" + UUID().uuidString
        var app = launch(runID, reset: true)
        func waitForLabel(_ identifier: String, _ value: String, contains: Bool = false) {
            let predicate = NSPredicate(format: contains ? "label CONTAINS %@" : "label == %@", value)
            let expectation = XCTNSPredicateExpectation(predicate: predicate, object: app.staticTexts[identifier])
            XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 15), .completed,
                           "Expected \(identifier): \(value); repository error: \(app.staticTexts["repository-error"].exists ? app.staticTexts["repository-error"].label : "none")")
        }
        func progress(_ value: String) { waitForLabel("import-progress", value) }
        func tapAction(_ identifier: String) {
            let button = app.buttons[identifier]
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 15), .completed,
                           "Expected actionable \(identifier); repository error: \(app.staticTexts["repository-error"].exists ? app.staticTexts["repository-error"].label : "none")")
            button.tap()
        }
        func applyNext() {
            tapAction("import-confirm")
            waitForLabel("import-confirmation", "Exact preview confirmed")
            tapAction("import-apply")
        }
        section("Import", app: app)
        app.buttons["import-preview-resume"].tap()
        XCTAssertTrue(app.staticTexts["import-counts"].waitForExistence(timeout: 15))
        waitForLabel("import-counts", "205 tasks · 0 projects · 0 unresolved sessions")
        progress("prepared · 0/3 batches · 0 applied entities")
        let sourceHash = app.staticTexts["import-source-hash"].label
        XCTAssertFalse(app.buttons["import-apply"].isEnabled)
        screenshot("import-preview-no-live-entities")
        applyNext()
        progress("applying · 1/3 batches · 100 applied entities")
        screenshot("import-partial")
        app.terminate()
        app = launch(runID, reset: false)
        section("Import", app: app)
        XCTAssertEqual(app.staticTexts["import-source-hash"].label, sourceHash)
        progress("applying · 1/3 batches · 100 applied entities")
        XCTAssertFalse(app.buttons["import-apply"].isEnabled)
        applyNext()
        progress("applying · 2/3 batches · 200 applied entities")
        tapAction("import-apply")
        progress("applied · 3/3 batches · 205 applied entities")
        tapAction("import-reconcile")
        waitForLabel("import-reconciliation", "Source unchanged · imported 205/205 · tasks 205/205 · projects 0/0 · sessions 0/0 · exact mapping/provenance matched · preexisting 6 entities and 0 outbox rows preserved", contains: true)
        screenshot("import-resumed-reconciled")
        tapAction("import-rollback")
        progress("rolled_back · 3/3 batches · 205 applied entities")
        tapAction("import-reconcile")
        waitForLabel("import-reconciliation", "Source unchanged · imported 0/0 · tasks 0/0 · projects 0/0 · sessions 0/0 · exact mapping/provenance matched · preexisting 6 entities and 0 outbox rows preserved", contains: true)
        XCTAssertEqual(app.staticTexts["import-source-hash"].label, sourceHash)
        screenshot("import-rolled-back")
        section("Lists", app: app)
        XCTAssertEqual(app.staticTexts["task-title-synthetic:task:a"].label, "Synthetic plan")
        XCTAssertEqual(app.staticTexts["task-title-synthetic:task:b"].label, "Synthetic Inbox task")
        app.terminate()
    }
    func testNormalLaunchRequiresAccountOnDisposableSimulator() {
        let app = XCUIApplication()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.staticTexts["repository-signed-out"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["repository-workspace-error"].exists)
        XCTAssertFalse(app.staticTexts["account-sign-in-error"].exists)
        XCTAssertFalse(app.staticTexts["synthetic-workspace"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["account-sign-in"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["legacy-workspace"].firstMatch.exists)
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
