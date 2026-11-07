import XCTest

@MainActor final class RepositoryTaskFlowsUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    private func launch(_ run: String, reset: Bool, failure: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--next-v2-synthetic-workspace", "--next-v2-synthetic-run-id", run, "--next-v2-synthetic-ui-fixtures"]
        if reset { app.launchArguments.append("--next-v2-synthetic-reset") }
        if failure { app.launchArguments.append("--next-v2-synthetic-fail-next-write") }
        app.launch(); XCTAssertTrue(app.staticTexts["synthetic-workspace"].waitForExistence(timeout: 20)); return app
    }
    private func wait(_ element: XCUIElement, _ predicate: String, value: Any? = nil, timeout: TimeInterval = 15) {
        let p = value.map { NSPredicate(format: predicate, argumentArray: [$0]) } ?? NSPredicate(format: predicate)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: p, object: element)], timeout: timeout), .completed, "Expected \(predicate) on \(element)")
    }
    private func reveal(_ element: XCUIElement, app: XCUIApplication) {
        for _ in 0..<14 { if element.exists && element.isHittable { return }; app.swipeUp() }
        for _ in 0..<14 { if element.exists && element.isHittable { return }; app.swipeDown() }
        XCTAssertTrue(element.isHittable, "Control unavailable: \(element)")
    }
    private func tap(_ element: XCUIElement, app: XCUIApplication, scroll: Bool = false) {
        if scroll { reveal(element, app: app) }
        wait(element, "exists == true AND enabled == true AND hittable == true"); element.tap()
    }
    private func replace(_ field: XCUIElement, _ text: String, app: XCUIApplication) {
        reveal(field, app: app); field.tap()
        let old = field.value as? String ?? ""
        if !old.isEmpty {
            field.press(forDuration: 1.1)
            let selectAll = app.menuItems["Select All"]
            if selectAll.waitForExistence(timeout: 2) { selectAll.tap(); field.typeText(XCUIKeyboardKey.delete.rawValue) }
            else { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        }
        field.typeText(text); wait(field, "value == %@", value: text)
    }
    private func screenshot(_ name: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    private func section(_ name: String, app: XCUIApplication) { tap(app.segmentedControls.buttons[name], app: app) }
    private func confirm(_ app: XCUIApplication) { tap(app.buttons["confirm-local-action"], app: app); wait(app.buttons["confirm-local-action"], "exists == false") }
    private func inspectAndCancel(_ app: XCUIApplication) {
        section("Outbox", app: app)
        let group = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "pending_local")).firstMatch
        tap(group, app: app, scroll: true)
        tap(app.buttons.matching(identifier: "Cancel local action").firstMatch, app: app, scroll: true)
        wait(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "cancelled")).firstMatch, "exists == true")
        section("Tasks", app: app)
    }
    private func action(_ id: String, _ label: String, app: XCUIApplication) {
        tap(app.buttons["task-actions-" + id], app: app, scroll: true); tap(app.buttons[label], app: app)
    }
    func testMoveCombinedEditorPreservesHierarchyThenCancelAndRelaunch() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        tap(app.buttons["edit-ui:task:move-root"], app: app, scroll: true)
        replace(app.textFields["task-editor-title"], "Moved outline", app: app)
        tap(app.buttons["task-editor-project"], app: app); tap(app.buttons["Design desk"], app: app)
        tap(app.buttons["task-editor-save"], app: app)
        XCTAssertTrue(app.staticTexts["action-counts"].waitForExistence(timeout: 15)); screenshot("ui-move-preview")
        confirm(app)
        reveal(app.staticTexts["task-title-ui:task:move-grand"], app: app)
        XCTAssertEqual(app.staticTexts["task-project-ui:task:move-grand"].label, "Design desk")
        XCTAssertEqual(app.staticTexts["task-title-ui:task:move-root"].label, "Moved outline")
        screenshot("ui-moved-hierarchy")
        app.terminate(); app = launch(run, reset: false)
        reveal(app.staticTexts["task-title-ui:task:move-root"], app: app)
        XCTAssertEqual(app.staticTexts["task-title-ui:task:move-root"].label, "Moved outline")
        inspectAndCancel(app)
        reveal(app.staticTexts["task-title-ui:task:move-root"], app: app)
        XCTAssertEqual(app.staticTexts["task-title-ui:task:move-root"].label, "Outline release")
        XCTAssertEqual(app.staticTexts["task-project-ui:task:move-grand"].label, "Move studio")
        screenshot("ui-move-cancelled-fresh-base"); app.terminate()
    }
    func testNestedSiblingReorderPersistsAndCollapseKeepsIdentity() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        action("ui:task:move-child", "Move down", app: app)
        wait(app.staticTexts["action-counts"], "label CONTAINS %@", value: "2 tasks")
        screenshot("ui-nested-reorder-preview"); confirm(app)
        let peer = app.staticTexts["task-title-ui:task:move-child-peer"], child = app.staticTexts["task-title-ui:task:move-child"]
        reveal(child, app: app); XCTAssertLessThan(peer.frame.minY, child.frame.minY)
        tap(app.buttons["expand-ui:task:move-root"], app: app, scroll: true); wait(child, "exists == false")
        tap(app.buttons["expand-ui:task:move-root"], app: app); reveal(child, app: app)
        XCTAssertLessThan(peer.frame.minY, child.frame.minY); screenshot("ui-nested-reordered")
        app.terminate(); app = launch(run, reset: false)
        reveal(app.staticTexts["task-title-ui:task:move-child"], app: app)
        XCTAssertLessThan(app.staticTexts["task-title-ui:task:move-child-peer"].frame.minY, app.staticTexts["task-title-ui:task:move-child"].frame.minY)
        inspectAndCancel(app); app.terminate()
    }
    func testSelectedOnlyDeletePromotesChildrenAndRetainsTheirSessionsAcrossRelaunch() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        action("ui:task:delete-root", "Delete task only…", app: app)
        wait(app.staticTexts["action-counts"], "label CONTAINS %@", value: "1 session"); screenshot("ui-selected-delete-preview"); confirm(app)
        XCTAssertFalse(app.staticTexts["task-title-ui:task:delete-root"].exists)
        reveal(app.staticTexts["task-title-ui:task:delete-child"], app: app); screenshot("ui-promoted-child")
        section("Schedule", app: app)
        XCTAssertFalse(app.staticTexts["session-ui:session:delete-root"].exists)
        reveal(app.staticTexts["session-ui:session:delete-child"], app: app); XCTAssertTrue(app.staticTexts["session-ui:session:delete-child"].exists)
        app.terminate(); app = launch(run, reset: false)
        reveal(app.staticTexts["task-title-ui:task:delete-child"], app: app)
        XCTAssertFalse(app.staticTexts["task-title-ui:task:delete-root"].exists)
        inspectAndCancel(app); reveal(app.staticTexts["task-title-ui:task:delete-root"], app: app); app.terminate()
    }
    func testSubtreeDeleteExplicitlyHidesTasksAndSessionsAcrossRelaunch() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        action("ui:task:delete-root", "Delete with subtasks…", app: app)
        wait(app.staticTexts["action-counts"], "label CONTAINS %@", value: "2 session"); confirm(app)
        XCTAssertFalse(app.staticTexts["task-title-ui:task:delete-child"].exists)
        XCTAssertFalse(app.staticTexts["task-title-ui:task:delete-grand"].exists); screenshot("ui-subtree-deleted")
        section("Schedule", app: app)
        XCTAssertFalse(app.staticTexts["session-ui:session:delete-root"].exists); XCTAssertFalse(app.staticTexts["session-ui:session:delete-child"].exists)
        app.terminate(); app = launch(run, reset: false)
        XCTAssertFalse(app.staticTexts["task-title-ui:task:delete-root"].exists)
        inspectAndCancel(app); reveal(app.staticTexts["task-title-ui:task:delete-root"], app: app); app.terminate()
    }
    func testProjectDeleteMoveToInboxPreservesHierarchyAndCanCancelAfterRelaunch() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        tap(app.buttons["manage-project-ui:project:inboxMove"], app: app, scroll: true)
        tap(app.buttons["project-delete-inbox"], app: app, scroll: true)
        XCTAssertTrue(app.staticTexts["action-counts"].waitForExistence(timeout: 15)); screenshot("ui-project-inbox-preview"); confirm(app)
        reveal(app.staticTexts["task-title-ui:task:inbox-child"], app: app)
        XCTAssertEqual(app.staticTexts["task-project-ui:task:inbox-child"].label, "Inbox")
        XCTAssertFalse(app.buttons["manage-project-ui:project:inboxMove"].exists)
        screenshot("ui-project-moved-inbox")
        app.terminate(); app = launch(run, reset: false)
        reveal(app.staticTexts["task-title-ui:task:inbox-child"], app: app)
        XCTAssertEqual(app.staticTexts["task-project-ui:task:inbox-child"].label, "Inbox")
        inspectAndCancel(app); reveal(app.buttons["manage-project-ui:project:inboxMove"], app: app); app.terminate()
    }
    func testProjectDeleteTrashHasExplicitSessionEffectsAndPersists() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        tap(app.buttons["manage-project-ui:project:trash"], app: app, scroll: true)
        tap(app.buttons["project-delete-trash"], app: app, scroll: true)
        wait(app.staticTexts["action-counts"], "label CONTAINS %@", value: "1 session"); screenshot("ui-project-trash-preview"); confirm(app)
        XCTAssertFalse(app.buttons["manage-project-ui:project:trash"].exists)
        XCTAssertFalse(app.staticTexts["task-title-ui:task:trash"].exists)
        app.terminate(); app = launch(run, reset: false)
        XCTAssertFalse(app.buttons["manage-project-ui:project:trash"].exists)
        inspectAndCancel(app); reveal(app.buttons["manage-project-ui:project:trash"], app: app); app.terminate()
    }
    func testProjectManagementPaletteCreateAndPendingCaptureGuard() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        tap(app.buttons["manage-project-ui:project:project"], app: app, scroll: true)
        replace(app.textFields["project-editor-title"], "Renamed palette studio", app: app)
        tap(app.buttons["project-editor-palette"], app: app); tap(app.buttons["indigoIris"], app: app)
        tap(app.buttons["project-editor-save"], app: app)
        reveal(app.staticTexts["Renamed palette studio"], app: app)
        wait(app.staticTexts["project-blocked-ui:project:project"], "exists == true")
        tap(app.buttons["add-project"], app: app)
        let title = app.textFields["project-editor-title"]; wait(title, "exists == true"); title.tap(); title.typeText("New local project")
        tap(app.buttons["project-editor-save"], app: app)
        reveal(app.staticTexts["New local project"], app: app); screenshot("ui-project-palette-pending")
        tap(app.buttons["add-task"], app: app); tap(app.buttons["task-editor-project"], app: app)
        let disabled = app.buttons["New local project · unavailable"]; wait(disabled, "exists == true"); XCTAssertFalse(disabled.isEnabled)
        app.terminate(); app = launch(run, reset: false)
        reveal(app.staticTexts["Renamed palette studio"], app: app)
        reveal(app.staticTexts["New local project"], app: app); app.terminate()
    }
    func testSyntheticOneShotBoundaryFailureKeepsDraftAndUnrelatedFreshBase() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true, failure: true)
        tap(app.buttons["edit-ui:task:edit"], app: app, scroll: true)
        replace(app.textFields["task-editor-title"], "Retained UI draft", app: app)
        tap(app.buttons["task-editor-save"], app: app)
        wait(app.staticTexts["editor-error"], "label CONTAINS %@", value: "Synthetic one-shot")
        XCTAssertEqual(app.textFields["task-editor-title"].value as? String, "Retained UI draft")
        screenshot("ui-failed-save-retained-draft")
        tap(app.buttons["Cancel"], app: app)
        reveal(app.staticTexts["task-title-ui:task:completion"], app: app)
        XCTAssertEqual(app.staticTexts["task-title-ui:task:completion"].label, "Concurrent synthetic update")
        XCTAssertEqual(app.staticTexts["task-title-ui:task:edit"].label, "Edit candidate")
        screenshot("ui-failure-preserves-unrelated-update")
        app.terminate(); app = launch(run, reset: false)
        reveal(app.staticTexts["task-title-ui:task:completion"], app: app)
        XCTAssertEqual(app.staticTexts["task-title-ui:task:completion"].label, "Concurrent synthetic update")
        XCTAssertEqual(app.staticTexts["task-title-ui:task:edit"].label, "Edit candidate"); app.terminate()
    }
}
