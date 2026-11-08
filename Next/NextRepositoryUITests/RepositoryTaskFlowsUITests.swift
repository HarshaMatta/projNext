import XCTest

@MainActor final class RepositoryTaskFlowsUITests: XCTestCase {
    private var currentApp: XCUIApplication?
    override func setUpWithError() throws { continueAfterFailure = false }
    private func launch(_ run: String, reset: Bool, failure: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--next-v2-synthetic-workspace", "--next-v2-synthetic-run-id", run, "--next-v2-synthetic-ui-fixtures"]
        if reset { app.launchArguments.append("--next-v2-synthetic-reset") }
        if failure { app.launchArguments.append("--next-v2-synthetic-fail-next-write") }
        app.launch(); currentApp = app; XCTAssertTrue(app.staticTexts["synthetic-workspace"].waitForExistence(timeout: 20)); return app
    }
    private func wait(_ element: XCUIElement, _ predicate: String, value: Any? = nil, timeout: TimeInterval = 15) {
        let p = value.map { NSPredicate(format: predicate, argumentArray: [$0]) } ?? NSPredicate(format: predicate)
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: p, object: element)], timeout: timeout)
        if result != .completed {
            screenshot("failed-observable-wait")
            if let app = currentApp { let a = XCTAttachment(string: app.debugDescription); a.name = "failed-wait-AX"; a.lifetime = .keepAlways; add(a) }
        }
        XCTAssertEqual(result, .completed, "Expected \(predicate) on \(element)")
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
        if !text.isEmpty { field.typeText(text) }; wait(field, "value == %@", value: text)
    }
    private func screenshot(_ name: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    private func saveTask(_ app: XCUIApplication, structural: Bool = false) {
        tap(app.buttons["task-editor-save"], app: app)
        if structural { wait(app.buttons["confirm-local-action"], "exists == true") }
        else { wait(app.textFields["task-editor-title"], "exists == false") }
    }
    private func saveProject(_ app: XCUIApplication) { tap(app.buttons["project-editor-save"], app: app); wait(app.textFields["project-editor-title"], "exists == false") }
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
        saveTask(app, structural: true)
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
        saveProject(app)
        reveal(app.staticTexts["Renamed palette studio"], app: app)
        wait(app.staticTexts["project-blocked-ui:project:project"], "exists == true")
        tap(app.buttons["add-project"], app: app)
        let title = app.textFields["project-editor-title"]; wait(title, "exists == true"); title.tap(); title.typeText("New local project")
        saveProject(app)
        reveal(app.staticTexts["New local project"], app: app); screenshot("ui-project-palette-pending")
        tap(app.buttons["add-task"], app: app); tap(app.buttons["task-editor-project"], app: app)
        let disabled = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "New local project · unavailable")).firstMatch; wait(disabled, "exists == true"); XCTAssertFalse(disabled.isEnabled)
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
    private func input(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        let any = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        reveal(any, app: app)
        let field = app.textFields[identifier]
        return field.exists ? field : app.textViews[identifier]
    }
    func testCaptureDetailsAndClearOptionalFieldsWithoutChangingSessions() {
        let run = "flow-" + UUID().uuidString; let app = launch(run, reset: true)
        tap(app.buttons["add-task"], app: app)
        let title = app.textFields["task-editor-title"]; wait(title, "exists == true"); title.tap(); title.typeText("Detailed captured task")
        let description = input(app, "task-editor-description"); description.tap(); description.typeText("Markdown **details**")
        tap(app.buttons["task-editor-project"], app: app); tap(app.buttons["Writing room"], app: app)
        tap(app.buttons["task-editor-parent"], app: app); tap(app.buttons["Edit candidate"], app: app)
        tap(app.buttons["task-editor-deadline-kind"], app: app, scroll: true); tap(app.buttons["Date only"], app: app)
        let date = app.textFields["task-editor-deadline"]; reveal(date, app: app); date.tap(); date.typeText("2026-12-25")
        tap(app.buttons["task-editor-priority"], app: app, scroll: true); tap(app.buttons["P1"], app: app)
        let effort = app.textFields["task-editor-effort"]; reveal(effort, app: app); effort.tap(); effort.typeText("900")
        let tags = input(app, "task-editor-tags"); reveal(tags, app: app); tags.tap(); tags.typeText("alpha")
        let links = input(app, "task-editor-links"); reveal(links, app: app); links.tap(); links.typeText("https://example.com/new")
        screenshot("ui-capture-full-details"); saveTask(app)
        reveal(app.staticTexts["Detailed captured task"], app: app)
        tap(app.buttons["edit-ui:task:edit"], app: app, scroll: true)
        tap(app.buttons["task-editor-deadline-kind"], app: app, scroll: true); tap(app.buttons["No deadline"], app: app)
        tap(app.buttons["task-editor-priority"], app: app, scroll: true); tap(app.buttons["None"], app: app)
        replace(app.textFields["task-editor-effort"], "", app: app)
        replace(input(app, "task-editor-tags"), "", app: app)
        replace(input(app, "task-editor-links"), "", app: app)
        saveTask(app)
        section("Schedule", app: app)
        XCTAssertFalse(app.staticTexts["deadline-ui:task:edit"].exists)
        reveal(app.staticTexts["session-ui:session:edit"], app: app)
        XCTAssertTrue(app.staticTexts["session-ui:session:edit"].label.contains("America/New_York"))
        reveal(app.staticTexts["session-synthetic:session:unresolved"], app: app)
        XCTAssertTrue(app.staticTexts["session-synthetic:session:unresolved"].label.contains("No instant inferred"))
        screenshot("ui-deadlines-and-unaltered-sessions")
        section("Outbox", app: app)
        let bytes = app.staticTexts["outbox-bytes-ui:task:edit"]; reveal(bytes, app: app)
        XCTAssertTrue(bytes.label.contains("\"due\":null")); XCTAssertTrue(bytes.label.contains("\"estimateSeconds\":null"))
        XCTAssertTrue(bytes.label.contains("\"tags\":[]")); XCTAssertTrue(bytes.label.contains("\"links\":[]")); XCTAssertFalse(bytes.label.contains("timing"))
        app.terminate()
    }
    func testDragSiblingSubtreeIsPreviewOnlyUntilOneConfirmation() {
        let run = "flow-" + UUID().uuidString; let app = launch(run, reset: true)
        let source = app.staticTexts["task-title-ui:task:move-root"], target = app.staticTexts["task-title-ui:task:move-peer"]
        reveal(source, app: app); reveal(target, app: app)
        source.press(forDuration: 1.0, thenDragTo: target)
        wait(app.buttons["confirm-local-action"], "exists == true")
        wait(app.staticTexts["action-counts"], "label CONTAINS %@", value: "2 tasks")
        screenshot("ui-drag-owner-preview"); confirm(app)
        reveal(source, app: app); XCTAssertLessThan(source.frame.minY, target.frame.minY)
        screenshot("ui-drag-subtree-reordered")
        section("Outbox", app: app)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "pending_local")).count, 1)
        app.terminate()
    }
}
