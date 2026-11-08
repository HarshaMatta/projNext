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
    private var observedModel: RepositoryWorkspaceModel?
    private func open(existing: RepositoryWorkspaceModel? = nil, accessible: Bool = false) async throws -> (NSWindow, RepositoryWorkspaceModel) {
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
        window.contentViewController = NSHostingController(rootView: RepositoryWorkspaceView(model: model, runID: "hosted-keyboard").environment(\.dynamicTypeSize, accessible ? .accessibility3 : .large))
        window.setContentSize(NSSize(width: 1100, height: 850))
        window.contentViewController?.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 850)
        window.makeKeyAndOrderFront(nil); window.layoutIfNeeded(); NSApp.activate(ignoringOtherApps: true)
        await wait("Owned window has native key focus at usable size") { window.isKeyWindow && window.contentView!.bounds.height >= 600 && window.firstResponder != nil && window.firstResponder !== window }
        return (window, model)
    }
    private func close(_ window: NSWindow) {
        if let sheet = window.attachedSheet { window.endSheet(sheet); sheet.close() }
        window.close()
    }
    private func wait(_ message: String, _ condition: @escaping () -> Bool) async {
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        let result = await XCTWaiter.fulfillment(of: [expected], timeout: 12)
        if result != .completed {
            let windows = NSApp.windows.map { "\($0.frame) key=\($0.isKeyWindow) responder=\(String(describing: $0.firstResponder)) sheet=\(String(describing: $0.attachedSheet))" }.joined(separator: "\n")
            let data = "\(message)\n\(windows)\nrepository: \(String(describing: observedModel?.snapshot))"
            let a = XCTAttachment(string: data); a.name = "native-key-failure"; a.lifetime = .keepAlways; add(a)
        }
        XCTAssertEqual(result, .completed, message)
    }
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
    func testActualWindowArrowReturnEscapeCompletionAndFocus() async throws {
        let (window, model) = try await open(); defer { close(window) }
        try key(window, code: 125, characters: String(UnicodeScalar(NSDownArrowFunctionKey)!))
        try key(window, code: 36, characters: "\r")
        await wait("Return edits the stable Inbox task selected by Arrow Down") { (window.attachedSheet?.firstResponder as? NSTextView)?.string == "Synthetic Inbox task" }
        XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
        try capture(window.attachedSheet ?? window, name: "mac-editor-focused")
        try key(window, code: 53, characters: "\u{1b}")
        await wait("Escape closes the editor without a mutation") { window.attachedSheet == nil }
        XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
        try key(window, code: 49, characters: " ")
        await wait("Space durably completes the same selected task") { model.snapshot?.outbox.count == 1 }
        XCTAssertEqual(model.snapshot?.outbox.first?.request.action, .completeTask)
        XCTAssertEqual(model.snapshot?.outbox.first?.request.entityId.rawValue, "synthetic:task:b")
        try capture(window, name: "mac-completion-pending")
    }
    func testActualWindowQuickCaptureShortcutAndReturnSave() async throws {
        let (window, model) = try await open(); defer { close(window) }
        XCTAssertTrue(window.performKeyEquivalent(with: try event(window, code: 45, characters: "n", modifiers: [.command, .shift])))
        await wait("Shortcut focuses the empty capture field editor") { (window.attachedSheet?.firstResponder as? NSTextView)?.string == "" }
        let responder = try XCTUnwrap(window.attachedSheet?.firstResponder as? NSTextView)
        responder.insertText("Mac keyboard capture")
        await wait("Native field editor contains typed capture") { responder.string == "Mac keyboard capture" }
        try key(window, code: 36, characters: "\r")
        await wait("Return saves capture once and dismisses its sheet") { window.attachedSheet == nil && model.tasks.contains { $0.content.title == "Mac keyboard capture" } }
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
        XCTAssertTrue(window.performKeyEquivalent(with: try event(window, code: 125, characters: down, modifiers: [.command, .option])))
        await wait("Reorder presents a real confirmation sheet") { window.attachedSheet != nil }
        XCTAssertTrue(model.snapshot?.actionGroups.isEmpty == true)
        try capture(window.attachedSheet ?? window, name: "mac-reorder-confirmation")
        try key(window, code: 36, characters: "\r")
        await wait("Return commits exactly one reorder group") { window.attachedSheet == nil && model.snapshot?.actionGroups.count == 1 }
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
        await wait("Delete opens confirmation without a write") { window.attachedSheet != nil }
        XCTAssertTrue(model.snapshot?.actionGroups.isEmpty == true)
        try key(window, code: 53, characters: "\u{1b}")
        await wait("Escape cancels only the unsaved review") { window.attachedSheet == nil }
        XCTAssertTrue(model.snapshot?.actionGroups.isEmpty == true)
        try key(window, code: 51, characters: "\u{7f}")
        await wait("Delete can be reviewed again") { window.attachedSheet != nil }
        try capture(window.attachedSheet ?? window, name: "mac-delete-confirmation")
        try key(window, code: 36, characters: "\r")
        await wait("Return confirms one deletion group") { window.attachedSheet == nil && model.snapshot?.actionGroups.count == 1 }
        XCTAssertTrue(try XCTUnwrap(model.snapshot).pendingLocalDeletion(for: DomainID("synthetic:task:b")))
    }
    func testLargeTypeLayoutKeepsNativeCaptureFocusAndControlsUsable() async throws {
        let (window, model) = try await open(accessible: true); defer { close(window) }
        XCTAssertGreaterThanOrEqual(window.contentView!.bounds.width, 720)
        XCTAssertTrue(window.performKeyEquivalent(with: try event(window, code: 45, characters: "n", modifiers: [.command, .shift])))
        await wait("Large-type capture still focuses its real field editor") { (window.attachedSheet?.firstResponder as? NSTextView)?.string == "" }
        try capture(window.attachedSheet ?? window, name: "mac-large-type-capture")
        try key(window, code: 53, characters: "\u{1b}")
        await wait("Large-type editor cancels without mutation") { window.attachedSheet == nil }
        XCTAssertTrue(model.snapshot?.outbox.isEmpty == true)
    }
}
#endif
