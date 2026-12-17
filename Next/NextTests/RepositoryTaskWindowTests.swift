#if os(macOS)
import XCTest
import SwiftUI
import AppKit
import NextDomain
import NextStorage
@testable import Next

/// Native keys target only test-owned windows. SwiftUI's virtual AX identifiers are
/// verified by XCUI on iOS; in-process Mac AX traversal is not a reliable test API.
@MainActor final class RepositoryTaskWindowTests: XCTestCase {
    func testSignedOutStartupAndSuccessfulSignOutAreNormalStates() async throws {
        let effects = AccountRuntimeEffects(loadCredentials: { nil }, clearCredentials: {},
            clearBinding: {}, clearProjection: {}, reloadWidgets: {}, invalidateEngine: { _ in })
        let session = AppRepositoryWorkspaceSession(open: {
            XCTFail("A signed-out user cannot open cached account data")
            return InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        }, effects: effects, usesAccount: true)
        await session.start()
        XCTAssertTrue(session.needsSignIn)
        XCTAssertNil(session.failure)
        XCTAssertNil(session.model)
        let active = AppRepositoryWorkspaceSession(open: {
            InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        }, effects: effects)
        await active.start()
        XCTAssertNotNil(active.model)
        await active.signOut()
        XCTAssertTrue(active.needsSignIn)
        XCTAssertNil(active.failure)
        XCTAssertNil(active.model)
    }

    private var observedModel: RepositoryWorkspaceModel?
    private var focusReceipt: [String: Any]?
    private static var interactiveFocusReleased = false
    private func focusAcknowledged(run: String, source: String) -> Bool {
        let url = URL(fileURLWithPath: "/private/tmp/nx023-mac-focus-ack.json")
        guard let bytes = try? Data(contentsOf: url),
              let ack = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { return false }
        return ack["run_uuid"] as? String == run && ack["source_sha"] as? String == source
            && ack["pid"] as? Int == Int(ProcessInfo.processInfo.processIdentifier)
    }
    private func focusTimeRemaining(since start: ContinuousClock.Instant) -> TimeInterval {
        let elapsed = (ContinuousClock.now - start).components
        return max(0, 180 - Double(elapsed.seconds) - Double(elapsed.attoseconds) / 1e18)
    }
    private let focusReceiptURL = URL(fileURLWithPath: "/private/tmp/nx023-mac-focus-ready.json")
    private func recordFocus(_ status: String, window: NSWindow) throws {
        guard var receipt = focusReceipt else { return }
        receipt["status"] = status; receipt["app_active"] = NSApp.isActive; receipt["is_key_window"] = window.isKeyWindow
        receipt["first_responder"] = window.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        receipt["updated_at"] = ISO8601DateFormatter().string(from: Date())
        try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys]).write(to: focusReceiptURL, options: .atomic)
        focusReceipt = receipt
    }
    private func open(existing: RepositoryWorkspaceModel? = nil, accessible: Bool = false,
                      scheduleDay: DateOnly? = nil) async throws -> (NSWindow, RepositoryWorkspaceModel) {
        let model: RepositoryWorkspaceModel
        if let existing { model = existing }
        else {
            let repo = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
            try await repo.cacheConfirmed(SyntheticWorkspaceSeed.records())
            model = RepositoryWorkspaceModel(repository: repo); await model.refresh()
        }
        observedModel = model
        let window = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 1100, height: 850), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let action = scheduleDay.map(WorkspaceLaunchAction.schedule)
        window.contentViewController = NSHostingController(rootView: RepositoryWorkspaceView(
            model: model, runID: "hosted-keyboard", initialSection: scheduleDay == nil ? .lists : .week,
            pendingAction: .constant(action)).environment(\.dynamicTypeSize, accessible ? .accessibility3 : .large))
        window.setContentSize(NSSize(width: 1100, height: 850))
        window.contentViewController?.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 850)
        do {
            let flag = ProcessInfo.processInfo.environment["NEXT_V2_MAC_INTERACTIVE_FOCUS"] ?? ""
            guard flag.isEmpty || flag == "1" else { throw NativeReadinessFailure.failed("Invalid interactive focus flag") }
            var handoff: (run: String, source: String, start: ContinuousClock.Instant)?
            if flag == "1" && !Self.interactiveFocusReleased {
                let source = ProcessInfo.processInfo.environment["NEXT_V2_MAC_TEST_SOURCE_SHA"] ?? ""
                guard source.range(of: "^[a-f0-9]{40}$", options: .regularExpression) != nil else { throw NativeReadinessFailure.failed("Interactive focus requires exact source SHA") }
                let run = UUID().uuidString
                let start = ContinuousClock.now
                handoff = (run, source, start)
                window.title = "NX023-Owned-" + run
                window.orderFront(nil); window.layoutIfNeeded()
                focusReceipt = ["pid": Int(ProcessInfo.processInfo.processIdentifier),
                    "app_url": Bundle.main.bundleURL.resolvingSymlinksInPath().path,
                    "window_title": window.title, "window_number": window.windowNumber,
                    "frame": ["x": Double(window.frame.minX), "y": Double(window.frame.minY), "width": Double(window.frame.width), "height": Double(window.frame.height)],
                    "source_sha": source, "run_uuid": run,
                    "expires_at": ISO8601DateFormatter().string(from: Date().addingTimeInterval(180))]
                try recordFocus("waitingFocus", window: window)
                print("NX023 focus readiness: \(focusReceiptURL.path) title=\(window.title) pid=\(ProcessInfo.processInfo.processIdentifier)")
                // The coordinator may click only the inert banner in this verified owned
                // window. No synthetic activation, callback invocation or key assertion bypass.
                try await wait("Genuine activation of the verified test-owned window", timeout: focusTimeRemaining(since: start)) { NSApp.isActive }
            } else {
                // Other installations share the bundle ID. Activate this running test host by URL.
                window.orderFront(nil)
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.allowsRunningApplicationSubstitution = false
                configuration.promptsUserIfNeeded = false
                let host = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL,
                                                                         configuration: configuration)
                guard host.processIdentifier == ProcessInfo.processInfo.processIdentifier else {
                    throw NativeReadinessFailure.failed("Launch Services selected a different test host")
                }
                try await wait("Application activation completes before requesting key window") { NSApp.isActive }
            }
            window.makeKeyAndOrderFront(nil); window.layoutIfNeeded()
            try await wait("Owned window has native key focus at usable size") {
                guard let responder = window.firstResponder as? NSView else { return false }
                return window.isKeyWindow && responder.window === window && window.contentView!.bounds.height >= 600
            }
            if let handoff {
                try recordFocus("focused", window: window)
                // Keep the verified process/window alive until the coordinator has
                // completed computer-use observation and explicitly released this nonce.
                try await wait("Coordinator releases the matching owned-window focus handoff", timeout: focusTimeRemaining(since: handoff.start)) {
                    self.focusAcknowledged(run: handoff.run, source: handoff.source)
                }
                try await wait("Real focus remains after coordinator release", timeout: min(12, focusTimeRemaining(since: handoff.start))) {
                    NSApp.isActive && window.isKeyWindow && (window.firstResponder as? NSView)?.window === window
                }
                Self.interactiveFocusReleased = true
                try recordFocus("released", window: window)
            }
            return (window, model)
        } catch {
            if focusReceipt?["window_number"] as? Int == window.windowNumber { try? recordFocus("failed", window: window) }
            close(window); throw error
        }
    }
    private func close(_ window: NSWindow) {
        let recordsThisWindow = focusReceipt?["window_number"] as? Int == window.windowNumber
        if let sheet = window.attachedSheet { window.endSheet(sheet); sheet.close() }
        window.close()
        if recordsThisWindow { try? recordFocus("closed", window: window) }
    }
    private func wait(_ message: String, timeout: TimeInterval = 12, _ condition: @escaping () -> Bool) async throws {
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        let result = await XCTWaiter.fulfillment(of: [expected], timeout: timeout)
        if result != .completed {
            let windows = NSApp.windows.map { "\($0.frame) key=\($0.isKeyWindow) responder=\(String(describing: $0.firstResponder)) sheet=\(String(describing: $0.attachedSheet))" }.joined(separator: "\n")
            let data = "\(message)\nappActive=\(NSApp.isActive) policy=\(NSApp.activationPolicy().rawValue) keyWindow=\(String(describing: NSApp.keyWindow))\n\(windows)\nrepository: \(String(describing: observedModel?.snapshot))"
            let a = XCTAttachment(string: data); a.name = "native-key-failure"; a.lifetime = .keepAlways; add(a)
        }
        XCTAssertEqual(result, .completed, message)
        if result != .completed { throw NativeReadinessFailure.failed(message) }
    }
    private enum NativeReadinessFailure: Error { case failed(String) }
    private func event(_ window: NSWindow, code: UInt16, characters: String, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        print("Native key code=\(code) modifiers=\(modifiers.rawValue) window=\(window.windowNumber) responder=\(String(describing: window.firstResponder))")
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
    private func key(_ window: NSWindow, code: UInt16, characters: String) throws {
        let target = window.attachedSheet ?? window, e = try event(target, code: code, characters: characters)
        if window.attachedSheet != nil && (code == 36 || code == 53), target.performKeyEquivalent(with: e) { return }
        NSApp.sendEvent(e)
    }
    private func capture(_ window: NSWindow, name: String) throws {
        let view = try XCTUnwrap(window.contentView), bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size); image.addRepresentation(bitmap)
        let attachment = XCTAttachment(image: image); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    func testActualScheduleWindowRendersAndAcceptsDayKeyboardShortcuts() async throws {
        let repo = InMemoryRepository(binding: SyntheticWorkspaceSeed.binding)
        try await repo.cacheConfirmed(SyntheticWorkspaceSeed.taskUIRecords())
        let model = RepositoryWorkspaceModel(repository: repo)
        await model.refresh()
        let date = try PlanningDay(containing: .now, timeZone: .current).date
        let (window, _) = try await open(existing: model, scheduleDay: date)
        defer { close(window) }
        try capture(window, name: "mac-schedule-day")
        let before = await repo.snapshot()
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        let advance = try event(window, code: 124, characters: right, modifiers: [.option])
        XCTAssertTrue(window.performKeyEquivalent(with: advance))
        try await Task.sleep(for: .milliseconds(200))
        try capture(window, name: "mac-schedule-next-day")
        let returnKey = try event(window, code: 123, characters: left, modifiers: [.option])
        XCTAssertTrue(window.performKeyEquivalent(with: returnKey))
        let after = await repo.snapshot()
        XCTAssertEqual(before, after)
    }

    func testActualWindowArrowReturnEscapeCompletionAndFocus() async throws {
        let (window, model) = try await open(); defer { close(window) }
        try key(window, code: 125, characters: String(UnicodeScalar(NSDownArrowFunctionKey)!))
        try key(window, code: 36, characters: "\r")
        try await wait("Return edits the stable Inbox task selected by Arrow Down") { (window.attachedSheet?.firstResponder as? NSTextView)?.string == "Synthetic Inbox task" }
        XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
        try capture(window.attachedSheet ?? window, name: "mac-editor-focused")
        try key(window, code: 53, characters: "\u{1b}")
        try await wait("Escape closes the editor without a mutation") { window.attachedSheet == nil }
        XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
        try key(window, code: 49, characters: " ")
        try await wait("Space durably completes the same selected task") { model.snapshot?.outbox.count == 1 }
        XCTAssertEqual(model.snapshot?.outbox.first?.request.action, .completeTask)
        XCTAssertEqual(model.snapshot?.outbox.first?.request.entityId.rawValue, "synthetic:task:b")
        try capture(window, name: "mac-completion-pending")
    }
    func testActualWindowQuickCaptureShortcutAndReturnSave() async throws {
        let (window, model) = try await open(); defer { close(window) }
        XCTAssertTrue(window.performKeyEquivalent(with: try event(window, code: 45, characters: "n", modifiers: [.command, .shift])))
        try await wait("Shortcut focuses the empty capture field editor") { (window.attachedSheet?.firstResponder as? NSTextView)?.string == "" }
        let responder = try XCTUnwrap(window.attachedSheet?.firstResponder as? NSTextView)
        responder.insertText("Mac keyboard capture")
        try await wait("Native field editor contains typed capture") { responder.string == "Mac keyboard capture" }
        try key(window, code: 36, characters: "\r")
        try await wait("Return saves capture once and dismisses its sheet") { window.attachedSheet == nil && model.tasks.contains { $0.content.title == "Mac keyboard capture" } }
        XCTAssertEqual(model.snapshot?.outbox.count, 1)
        try capture(window, name: "mac-keyboard-capture")
    }
    func testActualWindowSiblingReorderConfirmsOnceAndReopensFromSQLite() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NX023-mac-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("cache.sqlite")
        let repo = try SQLiteRepository(databaseURL: url, binding: SyntheticWorkspaceSeed.binding)
        try await repo.cacheConfirmed(SyntheticWorkspaceSeed.records())
        let model = RepositoryWorkspaceModel(repository: repo); await model.refresh()
        let (window, _) = try await open(existing: model)
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        try key(window, code: 125, characters: down); try key(window, code: 125, characters: down)
        // Observe stable selection through the actual editor, rather than racing a
        // disabled-dependent toolbar shortcut immediately after the arrow events.
        try key(window, code: 36, characters: "\r")
        try await wait("Arrows selected the stable Synthetic plan task") { (window.attachedSheet?.firstResponder as? NSTextView)?.string == "Synthetic plan" }
        try key(window, code: 53, characters: "\u{1b}")
        try await wait("Selected-task editor closes before one reorder equivalent") { window.attachedSheet == nil && window.firstResponder is NSView }
        XCTAssertTrue(window.performKeyEquivalent(with: try event(window, code: 125, characters: down, modifiers: [.command, .option])))
        try await wait("Reorder presents a real confirmation sheet") { window.attachedSheet != nil }
        XCTAssertTrue(model.snapshot?.actionGroups.isEmpty == true)
        try capture(window.attachedSheet ?? window, name: "mac-reorder-confirmation")
        try key(window, code: 36, characters: "\r")
        try await wait("Return commits exactly one reorder group") { window.attachedSheet == nil && model.snapshot?.actionGroups.count == 1 }
        let expected = try XCTUnwrap(model.snapshot)
        XCTAssertEqual(expected.actionGroups.first?.group.preview.effects.map(\.entityId.rawValue), ["synthetic:task:a", "synthetic:task:c"])
        XCTAssertEqual(model.tasks.filter { $0.content.projectId != nil }.map(\.id.rawValue), ["synthetic:task:c", "synthetic:task:a"])
        close(window); try await repo.close()
        let reopened = try SQLiteRepository(databaseURL: url, binding: SyntheticWorkspaceSeed.binding)
        let newModel = RepositoryWorkspaceModel(repository: reopened); await newModel.refresh()
        let (newWindow, _) = try await open(existing: newModel); defer { close(newWindow) }
        XCTAssertEqual(newModel.snapshot, expected)
        try capture(newWindow, name: "mac-reopened-pending-order")
        try await reopened.close()
    }
    func testActualWindowDeleteEscapeAndReturnUseExplicitConfirmation() async throws {
        let (window, model) = try await open(); defer { close(window) }
        try key(window, code: 125, characters: String(UnicodeScalar(NSDownArrowFunctionKey)!))
        try key(window, code: 51, characters: "\u{7f}")
        try await wait("Delete opens confirmation without a write") { window.attachedSheet != nil }
        XCTAssertTrue(model.snapshot?.actionGroups.isEmpty == true)
        try key(window, code: 53, characters: "\u{1b}")
        try await wait("Escape cancels only the unsaved review") { window.attachedSheet == nil }
        XCTAssertTrue(model.snapshot?.actionGroups.isEmpty == true)
        try key(window, code: 51, characters: "\u{7f}")
        try await wait("Delete can be reviewed again") { window.attachedSheet != nil }
        try capture(window.attachedSheet ?? window, name: "mac-delete-confirmation")
        try key(window, code: 36, characters: "\r")
        try await wait("Return confirms one deletion group") { window.attachedSheet == nil && model.snapshot?.actionGroups.count == 1 }
        XCTAssertTrue(try XCTUnwrap(model.snapshot).pendingLocalDeletion(for: DomainID("synthetic:task:b")))
    }
    func testLargeTypeLayoutKeepsNativeCaptureFocusAndControlsUsable() async throws {
        let (window, model) = try await open(accessible: true); defer { close(window) }
        XCTAssertGreaterThanOrEqual(window.contentView!.bounds.width, 720)
        XCTAssertTrue(window.performKeyEquivalent(with: try event(window, code: 45, characters: "n", modifiers: [.command, .shift])))
        try await wait("Large-type capture still focuses its real field editor") { (window.attachedSheet?.firstResponder as? NSTextView)?.string == "" }
        try capture(window.attachedSheet ?? window, name: "mac-large-type-capture")
        try key(window, code: 53, characters: "\u{1b}")
        try await wait("Large-type editor cancels without mutation") { window.attachedSheet == nil }
        XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
    }
}
#endif
