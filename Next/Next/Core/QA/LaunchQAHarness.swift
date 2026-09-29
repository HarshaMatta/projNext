#if DEBUG
import Foundation

@MainActor
enum LaunchQAHarness {
    enum State: String {
        case unlinked
        case empty
        case populated
        case schedule
        case warnings
    }

    static var requestedState: State? {
        guard let value = argumentValue(after: "--qa-state") else { return nil }
        return State(rawValue: value)
    }

    static var requestedTab: WorkspaceTab? {
        guard let value = argumentValue(after: "--qa-tab") else { return nil }
        return WorkspaceTab(rawValue: value)
    }

    static var isActive: Bool {
        requestedState != nil
    }

    static var disablesAnimations: Bool {
        ProcessInfo.processInfo.arguments.contains("--qa-disable-animations")
    }

    /// Exercises the real inspector without credentials or model/network access.
    static var usesMockAI: Bool {
        isActive && ProcessInfo.processInfo.arguments.contains("--qa-ai-available")
            && !ProcessInfo.processInfo.arguments.contains("--qa-ai-unavailable")
    }

    private static var preparedStores = Set<ObjectIdentifier>()

    @discardableResult
    static func prepareWorkspaceIfRequested(store: WorkspaceStore) -> Bool {
        #if os(macOS)
        NextLayoutTrace.record("QA prepare requested=\(String(describing: requestedState))")
        #endif
        guard let state = requestedState else { return false }
        guard state != .unlinked else { return true }
        // Theme reconstruction and window reopening must not recreate a live fixture.
        guard preparedStores.insert(ObjectIdentifier(store)).inserted else { return true }

        do {
            let root = try makeDisposableVault(for: state)
            store.linkWorkspaceFolder(at: root)
            #if os(macOS)
            NextLayoutTrace.record("QA fixture linked initialized=\(store.isInitialized)")
            #endif
        } catch {
            store.emitBanner("Unable to prepare the QA workspace")
        }
        return true
    }

    private static func argumentValue(after flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else {
            return nil
        }
        return arguments[index + 1]
    }

    private static func makeDisposableVault(for state: State) throws -> URL {
        let fileManager = FileManager.default
        let base = fileManager.temporaryDirectory
            .appendingPathComponent("NextQAHarness", isDirectory: true)
        let root = base.appendingPathComponent(state.rawValue, isDirectory: true)

        if fileManager.fileExists(atPath: root.path) {
            try fileManager.removeItem(at: root)
        }
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

        let projects = root.appendingPathComponent("01_Projects", isDirectory: true)
        try fileManager.createDirectory(at: projects, withIntermediateDirectories: true)

        try write(generalTasks(for: state), to: root.appendingPathComponent("General.tasks.md"))
        if state == .empty {
            try write("# Empty QA Workspace\n", to: root.appendingPathComponent("Welcome.md"))
        }
        if state != .empty {
            try write(projectTasks(for: state), to: projects.appendingPathComponent("Launch Review.tasks.md"))
            try write(projectNote, to: projects.appendingPathComponent("Launch Review.md"))
        }
        return root
    }

    private static func write(_ contents: String, to url: URL) throws {
        try Data(contents.utf8).write(to: url, options: .atomic)
    }

    private static func generalTasks(for state: State) -> String {
        switch state {
        case .empty, .unlinked:
            return ""
        case .populated:
            return """
            - [ ] Review launch dashboard [priority: P1] [estimate: 30m] [status: active] <!-- id: 10000000-0000-4000-8000-000000000001 -->
            - [x] Confirm iPhone release [status: completed] <!-- id: 10000000-0000-4000-8000-000000000002 -->
            """
        case .schedule:
            return """
            - [ ] Morning planning [date: \(today)] [time: 09:00-10:00] [status: scheduled] <!-- id: 30000000-0000-4000-8000-000000000001 -->
            - [ ] Overlapping review [date: \(today)] [time: 09:30-10:30] [status: scheduled] <!-- id: 30000000-0000-4000-8000-000000000002 -->
            - [ ] Unscheduled follow-up [priority: P2] [status: active] <!-- id: 30000000-0000-4000-8000-000000000003 -->
            """
        case .warnings:
            return """
            - [ ] Malformed launch task [date: 14/06/26] [time: 25:00] [status: scheduled] <!-- id: 40000000-0000-4000-8000-000000000001 -->
            - [ ] Invalid planning metadata [priority: urgent] [estimate: 2h75m] [status: active] <!-- id: 40000000-0000-4000-8000-000000000002 -->
            """
        }
    }

    private static func projectTasks(for state: State) -> String {
        switch state {
        case .schedule:
            return """
            - [ ] Afternoon launch review [date: \(today)] [time: 13:00-14:15] [priority: P1] [status: scheduled] <!-- id: 20000000-0000-4000-8000-000000000001 -->
            - [ ] Prepare release notes [priority: P2] [estimate: 45m] [status: active] <!-- id: 20000000-0000-4000-8000-000000000002 -->
            """
        case .warnings:
            return "- [ ] Duplicate metadata [priority: P1] [priority: P3] [status: active] <!-- id: 40000000-0000-4000-8000-000000000003 -->\n"
        case .empty, .unlinked, .populated:
            return """
            - [ ] Polish iPad navigation [date: \(today)] [time: 10:00-11:00] [priority: P1] [estimate: 1h] [status: scheduled] <!-- id: 20000000-0000-4000-8000-000000000001 -->
            - [ ] Verify Mac keyboard flow [priority: P2] [estimate: 30m] [status: active] <!-- id: 20000000-0000-4000-8000-000000000002 -->
            """
        }
    }

    private static var projectNote: String {
        """
        ---
        color: blue
        ---
        # Launch Review
        """
    }

    private static var today: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }
}
#endif
