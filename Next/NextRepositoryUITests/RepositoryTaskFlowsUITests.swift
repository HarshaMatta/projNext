import XCTest

@MainActor final class RepositoryTaskFlowsUITests: XCTestCase {
    private var currentApp: XCUIApplication?
    override func setUpWithError() throws { continueAfterFailure = false }
    private func launch(_ run: String, reset: Bool, failure: Bool = false, uiFixtures: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--next-v2-synthetic-workspace", "--next-v2-synthetic-run-id", run]
        if uiFixtures { app.launchArguments.append("--next-v2-synthetic-ui-fixtures") }
        if reset { app.launchArguments.append("--next-v2-synthetic-reset") }
        if failure { app.launchArguments.append("--next-v2-synthetic-fail-next-write") }
        app.launch(); currentApp = app
        XCTAssertTrue(app.staticTexts["synthetic-workspace"].waitForExistence(timeout: 20))
        section("Lists", app: app)
        return app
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
    private func dismissKeyboard(_ app: XCUIApplication) {
        // A fresh disposable simulator may show the system's slide-to-type lesson.
        // Dismiss only that observed OS introduction; never guess at app alerts.
        let introduction = app.otherElements["UIContinuousPathIntroductionView"]
        if introduction.exists {
            let next = introduction.buttons["Continue"]
            wait(next, "enabled == true AND hittable == true"); next.tap()
            wait(introduction, "exists == false")
        }
        guard app.keyboards.firstMatch.exists else { return }
        let done = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["task-editor-keyboard-done", "project-editor-keyboard-done"])).firstMatch
        if done.exists { wait(done, "enabled == true AND hittable == true"); done.tap(); wait(app.keyboards.firstMatch, "exists == false") }
    }
    private func scroll(_ app: XCUIApplication, up: Bool) {
        let form = app.collectionViews.matching(NSPredicate(format: "identifier IN %@", ["task-editor-form", "project-editor-form"])).firstMatch
        let list = app.scrollViews["task-list"]
        let surface = form.exists ? form : (list.exists ? list : app.collectionViews.firstMatch)
        let top = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let bottom = surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        (up ? bottom : top).press(forDuration: 0.05, thenDragTo: up ? top : bottom)
    }
    private func reveal(_ element: XCUIElement, app: XCUIApplication, preferTop: Bool = false) {
        dismissKeyboard(app)
        for up in (preferTop ? [false, true] : [true, false]) { for _ in 0..<18 { if element.exists && element.isHittable { return }; scroll(app, up: up) } }
        screenshot("failed-reveal")
        let a = XCTAttachment(string: app.debugDescription); a.name = "failed-reveal-AX"; a.lifetime = .keepAlways; add(a)
        XCTAssertTrue(element.isHittable, "Control unavailable: \(element)")
    }
    private func tap(_ element: XCUIElement, app: XCUIApplication, scroll: Bool = false) {
        dismissKeyboard(app)
        if scroll { reveal(element, app: app) }
        wait(element, "exists == true AND enabled == true AND hittable == true"); element.tap()
    }
    private func title(_ id: String, app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "task-title-" + id).firstMatch
    }
    private func replace(_ field: XCUIElement, _ text: String, app: XCUIApplication) {
        let controls = ["task-editor-title": "task-editor-clear-title", "task-editor-description": "task-editor-clear-description",
                        "task-editor-effort": "task-editor-clear-effort", "task-editor-tags": "task-editor-clear-tags", "task-editor-links": "task-editor-clear-links",
                        "project-editor-title": "project-editor-clear-title", "project-editor-notes": "project-editor-clear-notes"]
        guard let identifier = controls[field.identifier] else { XCTFail("Missing explicit clear control for \(field.identifier)"); return }
        let clear = app.buttons[identifier]; reveal(clear, app: app)
        if clear.isEnabled { tap(clear, app: app) }
        wait(field, "value == nil OR value == '' OR value == %@", value: field.placeholderValue ?? "")
        if field.identifier == "task-editor-title" { wait(app.buttons["task-editor-save"], "enabled == false") }
        if field.identifier == "project-editor-title" { wait(app.buttons["project-editor-save"], "enabled == false") }
        if !text.isEmpty {
            reveal(field, app: app); field.tap(); field.typeText(text); wait(field, "value == %@", value: text)
        }
    }
    private func screenshot(_ name: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    private func saveTask(_ app: XCUIApplication, structural: Bool = false) {
        tap(app.buttons["task-editor-save"], app: app)
        if structural { wait(app.buttons["confirm-local-action"], "exists == true") }
        else { wait(app.textFields["task-editor-title"], "exists == false") }
    }
    private func saveProject(_ app: XCUIApplication) { tap(app.buttons["project-editor-save"], app: app); wait(app.textFields["project-editor-title"], "exists == false") }
    private func section(_ name: String, app: XCUIApplication) {
        if ["Today", "Week", "Lists"].contains(name) {
            app.segmentedControls.buttons[name].tap()
        } else {
            app.buttons["workspace-more"].tap()
            app.buttons[name].firstMatch.tap()
        }
    }

    func testProjectViewCaptureTimelineAndPreferenceSurviveRelaunch() {
        let run = "project-view-" + UUID().uuidString
        var app = launch(run, reset: true, uiFixtures: false)
        let entryID = "open-project-synthetic:project"
        tap(app.buttons[entryID], app: app)
        wait(app.staticTexts["project-completed-effort"], "exists == true")
        let title = app.textFields["project-quick-title"]
        wait(title, "exists == true AND hittable == true")
        title.tap()
        title.typeText("Project quick capture\n")
        let created = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Project quick capture")).firstMatch
        wait(created, "exists == true")

        tap(app.segmentedControls.buttons["Timeline"], app: app)
        wait(app.buttons["project-timeline-today"], "exists == true")
        tap(app.buttons["project-timeline-today"], app: app)
        app.terminate()

        app = launch(run, reset: false, uiFixtures: false)
        tap(app.buttons[entryID], app: app)
        wait(app.buttons["project-timeline-today"], "exists == true")
        tap(app.segmentedControls.buttons["Linear"], app: app)
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Project quick capture"))
        wait(saved.firstMatch, "exists == true")
        XCTAssertEqual(saved.count, 1)
        screenshot("project-linear-reopened")
        app.terminate()
    }

    func testProjectTimelineMovesAndResizesAtFifteenMinuteScale() {
        let app = launch("timeline-edits-" + UUID().uuidString, reset: true)
        tap(app.buttons["open-project-ui:project:timeline"], app: app, scroll: true)
        tap(app.segmentedControls.buttons["Timeline"], app: app)
        let day = Calendar.current.startOfDay(for: Date())
        let civil = DateFormatter()
        civil.locale = Locale(identifier: "en_US_POSIX")
        civil.dateFormat = "yyyy-MM-dd"
        let header = app.buttons["project-timeline-date-" + civil.string(from: day)]
        if !header.isHittable { app.swipeUp(velocity: .slow) }
        tap(header, app: app)
        let session = app.buttons["project-session-ui:session:timeline"]
        if !session.isHittable { app.swipeUp(velocity: .slow) }
        wait(session, "hittable == true")
        func drag(_ fraction: CGFloat, _ start: TimeInterval, _ end: TimeInterval) {
            let point = session.coordinate(withNormalizedOffset: CGVector(dx: fraction, dy: 0.5))
            let moved = point.withOffset(CGVector(dx: 18, dy: 0))
            point.press(forDuration: 0.15, thenDragTo: moved)
            let preview = app.staticTexts["project-session-preview"]
            let expected = day.addingTimeInterval(start).ISO8601Format() + " to " + day.addingTimeInterval(end).ISO8601Format()
            wait(preview, "value == %@", value: expected)
            tap(app.buttons["Cancel"], app: app)
            wait(preview, "exists == false")
        }
        drag(0.5, 4500, 8100)
        drag(0.97, 3600, 8100)
        screenshot("timeline-zoom")
        app.terminate()
    }

    func testInstalledDeepLinksOpenCaptureProjectAndWeekWithoutSaving() throws {
        let app = launch("deep-links-" + UUID().uuidString, reset: true, uiFixtures: false)
        func open(_ raw: String) throws {
            app.open(try XCTUnwrap(URL(string: raw)))
            let openButton = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Open"].firstMatch
            if openButton.waitForExistence(timeout: 2) && openButton.isHittable { openButton.tap() }
        }

        try open("next://capture")
        wait(app.textFields["task-editor-title"], "exists == true")
        tap(app.buttons["Cancel"], app: app)
        wait(app.textFields["task-editor-title"], "exists == false")
        try open("next://project/synthetic:project")
        wait(app.staticTexts["project-completed-effort"], "exists == true")
        try open("next://schedule?date=2026-12-20")
        wait(app.buttons["schedule-day-2026-12-20"], "exists == true")
        XCTAssertTrue(app.buttons["schedule-day-2026-12-20"].isSelected)
        XCTAssertTrue(app.buttons["show-seven-days"].exists)
        app.terminate()
    }

    func testScheduleCalendarMovesAndResizesDraftsWithoutWriting() {
        let app = launch("schedule-canvas-" + UUID().uuidString, reset: true)
        section("Week", app: app)
        screenshot("schedule-week")
        let day = Calendar.current.startOfDay(for: Date())
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let today = app.buttons["schedule-day-" + formatter.string(from: day)]
        tap(today, app: app)
        let session = app.buttons["schedule-block-ui:session:timeline"]
        reveal(session, app: app)
        screenshot("schedule-day")
        let preview = app.staticTexts["project-session-preview"]
        func expectDraft(_ start: TimeInterval, _ end: TimeInterval) {
            let expected = day.addingTimeInterval(start).ISO8601Format() + " to " +
                day.addingTimeInterval(end).ISO8601Format()
            wait(preview, "value == %@", value: expected)
            tap(app.buttons["Cancel"], app: app)
            wait(preview, "exists == false")
        }
        tap(session, app: app)
        expectDraft(3600, 7200)
        for (fraction, start, end) in [(0.5, 4500.0, 8100.0), (0.98, 3600.0, 8100.0)] {
            let point = session.coordinate(withNormalizedOffset: CGVector(dx: fraction, dy: 0.5))
            point.press(forDuration: 0.15, thenDragTo: point.withOffset(CGVector(dx: 19, dy: 0)))
            expectDraft(start, end)
        }
        tap(session, app: app)
        expectDraft(3600, 7200)
        let nextDay = app.buttons["Next day"]
        reveal(nextDay, app: app, preferTop: true)
        tap(nextDay, app: app)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: day)!
        wait(app.buttons["schedule-day-" + formatter.string(from: tomorrow)], "selected == true")
        let reset = app.buttons["reset-widget-schedule-date"]
        reveal(reset, app: app, preferTop: true)
        tap(reset, app: app)
        reveal(session, app: app)
        app.terminate()
    }

    func testImportedSessionRequiresConfirmationAndPreservesIdentityAndDeadline() throws {
        let run = "schedule-imported-review-" + UUID().uuidString
        var app = launch(run, reset: true, uiFixtures: false)
        section("All days", app: app)
        let id = "synthetic:session:unresolved"
        let booking = app.buttons["session-open-" + id]
        reveal(booking, app: app)
        wait(booking, "label CONTAINS %@", value: "No instant inferred")
        let deadline = app.staticTexts["deadline-synthetic:task:b"]
        reveal(deadline, app: app, preferTop: true)
        let originalDeadline = deadline.label

        tap(booking, app: app, scroll: true)
        let heading = app.staticTexts["session-editor-heading"]
        wait(heading, "exists == true")
        let save = app.buttons["session-editor-save"]
        tap(save, app: app, scroll: true)
        let review = app.alerts["Confirm imported session times?"]
        wait(review, "exists == true")
        tap(review.buttons["Keep editing"], app: app)
        wait(heading, "exists == true")
        tap(app.buttons["Cancel"], app: app, scroll: true)
        wait(heading, "exists == false")
        section("Outbox", app: app)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "outbox-state-")).firstMatch.exists)

        section("All days", app: app)
        reveal(booking, app: app)
        wait(booking, "label CONTAINS %@", value: "No instant inferred")
        tap(booking, app: app)
        let zone = try XCTUnwrap(app.textFields["session-editor-zone"].value as? String)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        let early = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 1, minute: 30)))
        let end = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 2)))
        tap(save, app: app, scroll: true)
        wait(review, "exists == true")
        tap(review.buttons["Use these times"], app: app)
        wait(heading, "exists == false")
        app.terminate()

        app = launch(run, reset: false, uiFixtures: false)
        section("All days", app: app)
        let retained = app.buttons["session-open-" + id]
        reveal(retained, app: app)
        XCTAssertFalse(retained.label.contains("No instant inferred"))
        tap(retained, app: app)
        tap(app.buttons["Saved times in UTC"], app: app)
        let instants = app.staticTexts["session-saved-instants"]
        wait(instants, "label CONTAINS %@", value: early.ISO8601Format())
        wait(instants, "label CONTAINS %@", value: end.ISO8601Format())
        tap(app.buttons["Cancel"], app: app, scroll: true)
        wait(app.staticTexts["session-editor-heading"], "exists == false")
        let retainedDeadline = app.staticTexts["deadline-synthetic:task:b"]
        reveal(retainedDeadline, app: app, preferTop: true)
        XCTAssertEqual(retainedDeadline.label, originalDeadline)
        section("Outbox", app: app)
        let queued = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "outbox-state-"))
        XCTAssertEqual(queued.count, 1)
        wait(app.staticTexts["outbox-state-" + id], "label == %@", value: "pending")
        app.terminate()
    }

    func testScheduleBookingMenuHandsOffToMakeTimeWithoutStaging() {
        let app = launch("schedule-booking-menu-" + UUID().uuidString, reset: true)
        section("Week", app: app)
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        tap(app.buttons["schedule-day-" + formatter.string(from: now)], app: app)
        let booking = app.buttons["schedule-block-ui:session:timeline"]
        reveal(booking, app: app)
        let timeLabel = booking.label
        booking.press(forDuration: 0.8)
        tap(app.buttons["Find another time"], app: app)
        let done = app.buttons["make-time-close"]
        wait(done, "exists == true")
        XCTAssertTrue(app.staticTexts["Find another time"].exists)
        let replacing = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Replace ")).firstMatch
        reveal(replacing, app: app)
        XCTAssertTrue(replacing.exists)
        tap(done, app: app)
        wait(done, "exists == false")
        reveal(booking, app: app)
        XCTAssertEqual(booking.label, timeLabel)
        section("Outbox", app: app)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "outbox-state-")).firstMatch.exists)
        app.terminate()
    }

    func testWeekDaySelectionNarrowsAndRestoresAgenda() {
        let app = launch("week-selector-" + UUID().uuidString, reset: true, uiFixtures: false)
        section("Week", app: app)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let target = calendar.date(byAdding: .day, value: 2, to: today)!
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let selected = app.buttons["schedule-day-" + formatter.string(from: target)]
        tap(selected, app: app)
        let allDays = app.buttons["show-seven-days"]
        wait(allDays, "exists == true")
        tap(allDays, app: app)
        wait(allDays, "exists == false")
        tap(app.buttons["Next seven days"], app: app)
        let next = calendar.date(byAdding: .day, value: 7, to: today)!
        wait(app.buttons["schedule-day-" + formatter.string(from: next)], "exists == true")
        app.terminate()
    }

    func testListsSearchMatchesProjectAndTagsWithoutWriting() {
        let app = launch("lists-search-" + UUID().uuidString, reset: true)
        tap(app.buttons["workspace-search-button"], app: app)
        let search = app.textFields["workspace-task-search"]
        wait(search, "exists == true AND hittable == true")
        search.tap()
        search.typeText("Writing room draft")
        wait(app.staticTexts["task-title-ui:task:edit"], "exists == true")
        XCTAssertFalse(app.staticTexts["task-title-ui:task:delete-root"].exists)
        XCTAssertTrue(app.staticTexts["Clear search to reorder tasks."].exists)
        app.terminate()
    }

    func testMakeTimeFromTicketOpensFocusedWithoutStaging() {
        let app = launch("focused-" + UUID().uuidString, reset: true)
        tap(app.buttons["task-actions-ui:task:edit"], app: app, scroll: true)
        tap(app.buttons["Make time"], app: app)
        let focus = app.descendants(matching: .any).matching(identifier: "make-time-focus").firstMatch
        wait(focus, "label CONTAINS %@ OR value CONTAINS 'Edit candidate'", value: "Edit candidate")
        tap(app.buttons["make-time-close"], app: app)
        wait(focus, "exists == false")
        section("Outbox", app: app)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "outbox-state-")).firstMatch.exists)
        app.terminate()
    }

    func testWorkSessionEditsAndQueuedDeletionSurviveRelaunch() {
        let run = "sessions-" + UUID().uuidString
        var app = launch(run, reset: true)
        section("All days", app: app)

        let add = app.buttons["session-add"]
        tap(add, app: app, scroll: true)
        let task = app.buttons["session-task-ui:task:edit"]
        reveal(task, app: app)
        tap(task, app: app)
        let editor = app.staticTexts["session-editor-heading"]
        wait(editor, "exists == true")
        tap(app.buttons["session-editor-save"], app: app)
        wait(editor, "exists == false")

        let first = app.buttons["session-open-ui:session:edit"]
        tap(first, app: app, scroll: true)
        wait(editor, "exists == true")
        let zone = app.textFields["session-editor-zone"]
        wait(zone, "value == %@", value: "America/New_York")
        tap(app.buttons["session-editor-clear-zone"], app: app)
        zone.tap()
        zone.typeText("Asia/Tokyo\n")
        wait(zone, "value == %@", value: "Asia/Tokyo")
        tap(app.buttons["session-editor-save"], app: app)
        wait(editor, "exists == false")

        tap(app.buttons["session-open-ui:session:edit-second"], app: app, scroll: true)
        tap(app.buttons["session-editor-delete"], app: app)
        tap(app.buttons["Delete work session"], app: app)
        wait(editor, "exists == false")

        app.terminate()
        app = launch(run, reset: false)
        section("All days", app: app)
        let label = app.buttons["session-open-ui:session:edit"]
        reveal(label, app: app)
        wait(label, "label CONTAINS %@", value: "Asia/Tokyo")
        wait(label, "label CONTAINS %@", value: "Edit candidate")
        tap(label, app: app)
        tap(app.buttons["Saved times in UTC"], app: app)
        wait(app.staticTexts["session-saved-instants"], "label CONTAINS %@", value: "2026-11-05T14:00:00Z")
        tap(app.buttons["Cancel"], app: app)
        wait(app.staticTexts["session-editor-heading"], "exists == false")
        let deadline = app.staticTexts["deadline-ui:task:edit"]
        reveal(deadline, app: app, preferTop: true)
        wait(deadline, "label CONTAINS %@", value: "2026-12-01")

        section("Outbox", app: app)
        let created = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "outbox-state-local:session:")).firstMatch
        reveal(created, app: app, preferTop: true)
        wait(created, "label == %@", value: "pending")
        for id in ["ui:session:edit", "ui:session:edit-second"] {
            let state = app.staticTexts["outbox-state-" + id]
            reveal(state, app: app)
            wait(state, "label == %@", value: "pending")
        }
        app.terminate()
    }

    private func confirm(_ app: XCUIApplication) { tap(app.buttons["confirm-local-action"], app: app); wait(app.buttons["confirm-local-action"], "exists == false") }
    private func inspectAndCancel(_ app: XCUIApplication) {
        section("Outbox", app: app)
        let group = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "pending_local")).firstMatch
        reveal(group, app: app)
        let groupID = group.identifier
        tap(group, app: app)
        let cancel = app.buttons["cancel-" + groupID]
        tap(cancel, app: app, scroll: true); wait(cancel, "enabled == false")
        let status = app.descendants(matching: .any).matching(identifier: groupID).firstMatch
        reveal(status, app: app); wait(status, "label CONTAINS %@", value: "cancelled")
        section("Lists", app: app)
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
        reveal(title("ui:task:move-grand", app: app), app: app)
        XCTAssertEqual(app.staticTexts["task-project-ui:task:move-grand"].label, "Design desk")
        XCTAssertEqual(title("ui:task:move-root", app: app).label, "Moved outline")
        screenshot("ui-moved-hierarchy")
        app.terminate(); app = launch(run, reset: false)
        reveal(title("ui:task:move-root", app: app), app: app)
        XCTAssertEqual(title("ui:task:move-root", app: app).label, "Moved outline")
        inspectAndCancel(app)
        reveal(title("ui:task:move-root", app: app), app: app)
        XCTAssertEqual(title("ui:task:move-root", app: app).label, "Outline release")
        XCTAssertEqual(app.staticTexts["task-project-ui:task:move-grand"].label, "Move studio")
        screenshot("ui-move-cancelled-fresh-base"); app.terminate()
    }
    func testNestedSiblingReorderPersistsAndCollapseKeepsIdentity() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        action("ui:task:move-child", "Move down", app: app)
        wait(app.staticTexts["action-counts"], "label CONTAINS %@", value: "2 tasks")
        screenshot("ui-nested-reorder-preview"); confirm(app)
        let peer = title("ui:task:move-child-peer", app: app), child = title("ui:task:move-child", app: app)
        reveal(child, app: app); XCTAssertLessThan(peer.frame.minY, child.frame.minY)
        tap(app.buttons["expand-ui:task:move-root"], app: app, scroll: true); wait(child, "exists == false")
        tap(app.buttons["expand-ui:task:move-root"], app: app); reveal(child, app: app)
        XCTAssertLessThan(peer.frame.minY, child.frame.minY); screenshot("ui-nested-reordered")
        app.terminate(); app = launch(run, reset: false)
        reveal(title("ui:task:move-child", app: app), app: app)
        XCTAssertLessThan(title("ui:task:move-child-peer", app: app).frame.minY, title("ui:task:move-child", app: app).frame.minY)
        inspectAndCancel(app); app.terminate()
    }
    func testSelectedOnlyDeletePromotesChildrenAndRetainsTheirSessionsAcrossRelaunch() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        action("ui:task:delete-root", "Delete task only…", app: app)
        wait(app.staticTexts["action-counts"], "label CONTAINS %@", value: "1 session"); screenshot("ui-selected-delete-preview"); confirm(app)
        XCTAssertFalse(title("ui:task:delete-root", app: app).exists)
        reveal(title("ui:task:delete-child", app: app), app: app); screenshot("ui-promoted-child")
        section("All days", app: app)
        XCTAssertFalse(app.staticTexts["session-ui:session:delete-root"].exists)
        reveal(app.staticTexts["session-ui:session:delete-child"], app: app); XCTAssertTrue(app.staticTexts["session-ui:session:delete-child"].exists)
        app.terminate(); app = launch(run, reset: false)
        reveal(title("ui:task:delete-child", app: app), app: app)
        XCTAssertFalse(title("ui:task:delete-root", app: app).exists)
        inspectAndCancel(app); reveal(title("ui:task:delete-root", app: app), app: app); app.terminate()
    }
    func testSubtreeDeleteExplicitlyHidesTasksAndSessionsAcrossRelaunch() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        action("ui:task:delete-root", "Delete with subtasks…", app: app)
        wait(app.staticTexts["action-counts"], "label CONTAINS %@", value: "2 session"); confirm(app)
        XCTAssertFalse(title("ui:task:delete-child", app: app).exists)
        XCTAssertFalse(title("ui:task:delete-grand", app: app).exists); screenshot("ui-subtree-deleted")
        section("All days", app: app)
        XCTAssertFalse(app.staticTexts["session-ui:session:delete-root"].exists); XCTAssertFalse(app.staticTexts["session-ui:session:delete-child"].exists)
        app.terminate(); app = launch(run, reset: false)
        XCTAssertFalse(title("ui:task:delete-root", app: app).exists)
        inspectAndCancel(app); reveal(title("ui:task:delete-root", app: app), app: app); app.terminate()
    }
    func testProjectDeleteMoveToInboxPreservesHierarchyAndCanCancelAfterRelaunch() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        tap(app.buttons["manage-project-ui:project:inboxMove"], app: app, scroll: true)
        tap(app.buttons["project-delete-inbox"], app: app, scroll: true)
        XCTAssertTrue(app.staticTexts["action-counts"].waitForExistence(timeout: 15)); screenshot("ui-project-inbox-preview"); confirm(app)
        reveal(title("ui:task:inbox-child", app: app), app: app)
        XCTAssertEqual(app.staticTexts["task-project-ui:task:inbox-child"].label, "Inbox")
        XCTAssertFalse(app.buttons["manage-project-ui:project:inboxMove"].exists)
        screenshot("ui-project-moved-inbox")
        app.terminate(); app = launch(run, reset: false)
        reveal(title("ui:task:inbox-child", app: app), app: app)
        XCTAssertEqual(app.staticTexts["task-project-ui:task:inbox-child"].label, "Inbox")
        inspectAndCancel(app); reveal(app.buttons["manage-project-ui:project:inboxMove"], app: app); app.terminate()
    }
    func testProjectDeleteTrashHasExplicitSessionEffectsAndPersists() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        tap(app.buttons["manage-project-ui:project:trash"], app: app, scroll: true)
        tap(app.buttons["project-delete-trash"], app: app, scroll: true)
        wait(app.staticTexts["action-counts"], "label CONTAINS %@", value: "1 session"); screenshot("ui-project-trash-preview"); confirm(app)
        XCTAssertFalse(app.buttons["manage-project-ui:project:trash"].exists)
        XCTAssertFalse(title("ui:task:trash", app: app).exists)
        app.terminate(); app = launch(run, reset: false)
        XCTAssertFalse(app.buttons["manage-project-ui:project:trash"].exists)
        inspectAndCancel(app); reveal(app.buttons["manage-project-ui:project:trash"], app: app); app.terminate()
    }
    func testProjectManagementGuardsPendingEditButAllowsNewProjectCapture() {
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
        let disabled = app.buttons["Renamed palette studio · unavailable"]
        wait(disabled, "exists == true"); XCTAssertFalse(disabled.isEnabled)
        tap(app.buttons["New local project"], app: app)
        let task = app.textFields["task-editor-title"]
        task.tap(); task.typeText("Offline ticket")
        saveTask(app)
        app.terminate(); app = launch(run, reset: false)
        reveal(app.staticTexts["Renamed palette studio"], app: app)
        // The project heading and the ticket subtitle share a label. Resolve the
        // reopened ticket first, then check the membership on that exact row.
        let edit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'edit-' AND label == %@", "Edit Offline ticket")).firstMatch
        reveal(edit, app: app, preferTop: true)
        let id = String(edit.identifier.dropFirst("edit-".count))
        XCTAssertEqual(self.title(id, app: app).label, "Offline ticket")
        XCTAssertEqual(app.staticTexts["task-project-" + id].label, "New local project")
        app.terminate()
    }
    func testSyntheticOneShotBoundaryFailureKeepsDraftAndUnrelatedFreshBase() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true, failure: true)
        tap(app.buttons["edit-ui:task:edit"], app: app, scroll: true)
        replace(app.textFields["task-editor-title"], "Retained UI draft", app: app)
        tap(app.buttons["task-editor-save"], app: app)
        reveal(app.staticTexts["editor-error"], app: app)
        wait(app.staticTexts["editor-error"], "label CONTAINS %@", value: "Synthetic one-shot")
        reveal(app.textFields["task-editor-title"], app: app, preferTop: true)
        XCTAssertEqual(app.textFields["task-editor-title"].value as? String, "Retained UI draft")
        screenshot("ui-failed-save-retained-draft")
        tap(app.buttons["Cancel"], app: app)
        reveal(title("ui:task:completion", app: app), app: app)
        XCTAssertEqual(title("ui:task:completion", app: app).label, "Concurrent synthetic update")
        XCTAssertEqual(title("ui:task:edit", app: app).label, "Edit candidate")
        screenshot("ui-failure-preserves-unrelated-update")
        app.terminate(); app = launch(run, reset: false)
        reveal(title("ui:task:completion", app: app), app: app)
        XCTAssertEqual(title("ui:task:completion", app: app).label, "Concurrent synthetic update")
        XCTAssertEqual(title("ui:task:edit", app: app).label, "Edit candidate"); app.terminate()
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
        tap(app.buttons["task-editor-details"], app: app)
        let description = input(app, "task-editor-description"); description.tap(); description.typeText("Markdown **details**")
        tap(app.buttons["task-editor-project"], app: app); tap(app.buttons["Writing room"], app: app)
        tap(app.buttons["task-editor-parent"], app: app); tap(app.buttons["Edit candidate"], app: app)
        tap(app.buttons["task-editor-deadline-kind"], app: app, scroll: true); tap(app.buttons["Date only"], app: app)
        let date = app.datePickers["task-editor-deadline"]; reveal(date, app: app); XCTAssertTrue(date.exists)
        tap(app.buttons["task-editor-priority"], app: app, scroll: true); tap(app.buttons["P1"], app: app)
        let effort = app.textFields["task-editor-effort"]; reveal(effort, app: app); effort.tap(); effort.typeText("15")
        let tags = input(app, "task-editor-tags"); reveal(tags, app: app); tags.tap(); tags.typeText("alpha")
        let links = input(app, "task-editor-links"); reveal(links, app: app); links.tap(); links.typeText("https://example.com/new")
        screenshot("ui-capture-full-details"); saveTask(app)
        reveal(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Detailed captured task")).firstMatch, app: app)
        tap(app.buttons["edit-ui:task:edit"], app: app, scroll: true)
        tap(app.buttons["task-editor-deadline-kind"], app: app, scroll: true); tap(app.buttons["No deadline"], app: app)
        tap(app.buttons["task-editor-priority"], app: app, scroll: true); tap(app.buttons["None"], app: app)
        replace(app.textFields["task-editor-effort"], "", app: app)
        replace(input(app, "task-editor-tags"), "", app: app)
        replace(input(app, "task-editor-links"), "", app: app)
        saveTask(app)
        section("All days", app: app)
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
    func testCompletionAndIndependentReopenPersistWithoutAcknowledgingPendingRecords() {
        let run = "flow-" + UUID().uuidString; var app = launch(run, reset: true)
        tap(app.buttons["toggle-ui:task:completion"], app: app, scroll: true)
        wait(app.buttons["completed-ui:project:edit"], "exists == true")
        tap(app.buttons["completed-synthetic:project"], app: app, scroll: true)
        tap(app.buttons["toggle-synthetic:task:c"], app: app, scroll: true)
        reveal(app.staticTexts["task-status-synthetic:task:c"], app: app, preferTop: true)
        wait(app.staticTexts["task-status-synthetic:task:c"], "label == %@", value: "open")
        for phase in 0..<2 {
            if phase == 1 { app.terminate(); app = launch(run, reset: false) }
            tap(app.buttons["completed-ui:project:edit"], app: app, scroll: true)
            let completed = app.staticTexts["task-status-ui:task:completion"]
            reveal(completed, app: app); wait(completed, "label == %@", value: "completed")
            wait(app.buttons["toggle-ui:task:completion"], "enabled == false")
            XCTAssertEqual(app.buttons["toggle-ui:task:completion"].value as? String, "Completed")
            let reopened = app.staticTexts["task-status-synthetic:task:c"]
            reveal(reopened, app: app, preferTop: true); wait(reopened, "label == %@", value: "open")
            wait(app.buttons["toggle-synthetic:task:c"], "enabled == false")
            let recurring = app.buttons["toggle-ui:task:recurring"]
            reveal(recurring, app: app); XCTAssertFalse(recurring.isEnabled)
            screenshot(phase == 0 ? "ui-completion-reopen-pending" : "ui-completion-reopen-relaunched")
            section("Outbox", app: app)
            let completedBytes = app.staticTexts["outbox-bytes-ui:task:completion"]
            reveal(completedBytes, app: app); XCTAssertTrue(completedBytes.label.contains("\"action\":\"complete_task\""))
            let reopenedBytes = app.staticTexts["outbox-bytes-synthetic:task:c"]
            reveal(reopenedBytes, app: app); XCTAssertTrue(reopenedBytes.label.contains("\"action\":\"reopen_task\""))
            XCTAssertFalse(app.staticTexts["outbox-state-ui:task:recurring"].exists)
        }
        app.terminate()
    }
    // The same layout case is valid at the default size. A Large Type claim requires
    // the runner's actual simulator content_size set/query receipt, not this name.
    func testEditorLayoutAndPendingStateRemainUsable() {
        let run = "layout-" + UUID().uuidString; let app = launch(run, reset: true, uiFixtures: false)
        tap(app.buttons["edit-synthetic:task:a"], app: app, scroll: true)
        replace(app.textFields["task-editor-title"], "Layout sample", app: app)
        let effort = input(app, "task-editor-effort"); effort.tap(); effort.typeText("10")
        let tags = input(app, "task-editor-tags"); tags.tap(); tags.typeText("layout")
        let links = input(app, "task-editor-links"); links.tap(); links.typeText("https://example.com/layout")
        dismissKeyboard(app); reveal(app.buttons["task-editor-clear-effort"], app: app, preferTop: true)
        screenshot("ui-layout-filled-editor"); saveTask(app)
        reveal(app.staticTexts["task-blocked-synthetic:task:a"], app: app)
        XCTAssertTrue(app.staticTexts["task-blocked-synthetic:task:a"].label.contains("Saved locally"))
        tap(app.buttons["edit-synthetic:task:a"], app: app, scroll: true)
        wait(app.buttons["task-editor-save"], "enabled == false")
        wait(app.buttons["task-editor-clear-title"], "enabled == false")
        XCTAssertEqual(app.textFields["task-editor-title"].value as? String, "Layout sample")
        reveal(app.staticTexts["editor-read-only"], app: app)
        screenshot("ui-layout-pending-readonly")
        tap(app.buttons["Cancel"], app: app); app.terminate()
    }
    func testDragSiblingSubtreeIsPreviewOnlyUntilOneConfirmation() {
        let run = "flow-" + UUID().uuidString; let app = launch(run, reset: true)
        let source = app.images["task-drag-ui:task:move-peer"], target = app.images["task-drag-ui:task:move-root"]
        reveal(source, app: app); reveal(target, app: app)
        source.press(forDuration: 0.5, thenDragTo: target)
        wait(app.buttons["confirm-local-action"], "exists == true")
        wait(app.staticTexts["action-counts"], "label CONTAINS %@", value: "2 tasks")
        screenshot("ui-drag-owner-preview"); confirm(app)
        let peer = title("ui:task:move-peer", app: app), root = title("ui:task:move-root", app: app)
        reveal(root, app: app); XCTAssertLessThan(peer.frame.minY, root.frame.minY)
        screenshot("ui-drag-subtree-reordered")
        section("Outbox", app: app)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "pending_local")).count, 1)
        app.terminate()
    }
}
