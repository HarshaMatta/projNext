import Foundation

nonisolated enum RepositoryLaunchRoute: Equatable {
    case normal, hostedTest, invalid(String)
    #if DEBUG
    case synthetic(SyntheticWorkspaceConfiguration)
    #endif

    static func select(arguments: [String], environment: [String: String]) -> Self {
        let flag = "--next-v2-synthetic-workspace"
        let run = "--next-v2-synthetic-run-id"
        let reset = "--next-v2-synthetic-reset"
        let uiFixtures = "--next-v2-synthetic-ui-fixtures"
        let failNext = "--next-v2-synthetic-fail-next-write"
        let related = arguments.filter { $0.hasPrefix("--next-v2-synthetic") }
        if !related.isEmpty {
            #if DEBUG
            guard related.allSatisfy({ [flag, run, reset, uiFixtures, failNext].contains($0) }),
                  arguments.filter({ $0 == flag }).count == 1,
                  arguments.filter({ $0 == run }).count == 1,
                  arguments.filter({ $0 == reset }).count <= 1,
                  arguments.filter({ $0 == uiFixtures }).count <= 1,
                  arguments.filter({ $0 == failNext }).count <= 1,
                  !arguments.contains(failNext) || arguments.contains(uiFixtures),
                  let index = arguments.firstIndex(of: run), index + 1 < arguments.count,
                  !arguments[index + 1].hasPrefix("--"),
                  SyntheticWorkspaceConfiguration.validRunID(arguments[index + 1]) else {
                return .invalid("Expected one synthetic flag and a valid run ID; reset is optional.")
            }
            return .synthetic(SyntheticWorkspaceConfiguration(runID: arguments[index + 1], reset: arguments.contains(reset), uiFixtures: arguments.contains(uiFixtures), failNextWrite: arguments.contains(failNext)))
            #else
            return .invalid("Synthetic workspaces require a Debug build.")
            #endif
        }
        return AppRuntimeEnvironment.isHostedUnitTest(environment: environment) ? .hostedTest : .normal
    }
}

#if DEBUG
nonisolated struct SyntheticWorkspaceConfiguration: Equatable, Sendable {
    let runID: String
    let reset: Bool
    let uiFixtures: Bool
    let failNextWrite: Bool
    init(runID: String, reset: Bool, uiFixtures: Bool = false, failNextWrite: Bool = false) {
        self.runID = runID; self.reset = reset; self.uiFixtures = uiFixtures; self.failNextWrite = failNextWrite
    }
    static func validRunID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 64 && value.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }

    /// No caller-supplied paths. Reject symlinks before reset or SQLite can follow them.
    func prepareRunRoot() throws -> URL {
        guard Self.validRunID(runID), !failNextWrite || uiFixtures else { throw CocoaError(.fileWriteInvalidFileName) }
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
        let base = support.appendingPathComponent("NextV2Synthetic", isDirectory: true)
        let root = base.appendingPathComponent(runID, isDirectory: true)
        for url in [base, root, root.appendingPathComponent("workspace.sqlite"),
                    root.appendingPathComponent("workspace.sqlite-wal"), root.appendingPathComponent("workspace.sqlite-shm")] {
            if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
        if reset && FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
#endif
