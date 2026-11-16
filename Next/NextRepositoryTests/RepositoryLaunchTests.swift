import XCTest
import Combine
import NextDomain
import NextStorage
@testable import Next

final class RepositoryLaunchTests: XCTestCase {
    @MainActor func testInstalledServiceHolderCreatesOnceOnlyForNormalRoute() {
        var calls = 0
        func factory() -> SyntheticServiceProbe { calls += 1; return SyntheticServiceProbe() }
        let normal = RouteServices(route: .normal, makeLegacy: factory)
        let identity = normal.legacy
        XCTAssertTrue(normal.legacy === identity)
        XCTAssertTrue(normal.legacy === identity)
        XCTAssertEqual(calls, 1)
        for route in [RepositoryLaunchRoute.hostedTest, .invalid("test"), .synthetic(.init(runID: "test", reset: false))] {
            let isolated = RouteServices(route: route, makeLegacy: factory)
            XCTAssertNil(isolated.legacy)
        }
        XCTAssertEqual(calls, 1)
    }
    private let flag = "--next-v2-synthetic-workspace"
    private let run = "--next-v2-synthetic-run-id"
    private let reset = "--next-v2-synthetic-reset"
    func testNormalHostedAndSyntheticRoutesAreSeparate() {
        XCTAssertEqual(RepositoryLaunchRoute.select(arguments: ["Next"], environment: [:]), .normal)
        let hosted = ["XCTestConfigurationFilePath": "/tmp/synthetic"]
        XCTAssertEqual(RepositoryLaunchRoute.select(arguments: ["Next"], environment: hosted), .hostedTest)
        XCTAssertEqual(RepositoryLaunchRoute.select(arguments: ["Next", flag, run, "test-123"], environment: hosted),
                       .synthetic(.init(runID: "test-123", reset: false)))
        XCTAssertTrue(AppRuntimeEnvironment.isHostedUnitTest)
    }
    func testMalformedDuplicateAndOrphanConfigurationFailsClosed() {
        let cases = [[flag, run, reset], [flag], [run, "test"], [reset], [flag, run, "../vault"], [flag, run, "/tmp/vault"],
                     [flag, flag, run, "test"], [flag, run, "test", run, "another"],
                     [flag, run, "test", reset, reset], [flag, run, ""], [flag, run, "test", "--next-v2-synthetic-path"],
                     [flag, run, String(repeating: "a", count: 65)]]
        for args in cases {
            guard case .invalid = RepositoryLaunchRoute.select(arguments: ["Next"] + args, environment: [:]) else {
                XCTFail("Invalid synthetic configuration fell through: \(args)"); continue
            }
        }
    }
    func testSyntheticRootIsDedicatedAndResetOnlyRemovesSelectedRun() throws {
        let runID = "unit-" + UUID().uuidString
        let config = SyntheticWorkspaceConfiguration(runID: runID, reset: false)
        let root = try config.prepareRunRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(root.lastPathComponent, runID)
        XCTAssertEqual(root.deletingLastPathComponent().lastPathComponent, "NextV2Synthetic")
        let sibling = try SyntheticWorkspaceConfiguration(runID: runID + "-sibling", reset: false).prepareRunRoot()
        defer { try? FileManager.default.removeItem(at: sibling) }
        try Data("selected".utf8).write(to: root.appendingPathComponent("marker"))
        try Data("untouched".utf8).write(to: sibling.appendingPathComponent("marker"))
        let resetRoot = try SyntheticWorkspaceConfiguration(runID: runID, reset: true).prepareRunRoot()
        XCTAssertEqual(root, resetRoot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("marker").path))
        XCTAssertEqual(try String(contentsOf: sibling.appendingPathComponent("marker"), encoding: .utf8), "untouched")
        XCTAssertThrowsError(try SyntheticWorkspaceConfiguration(runID: "../vault", reset: true).prepareRunRoot())
    }
    func testSymlinkRunAndDatabaseFailClosedBeforeReset() throws {
        let id = "symlink-" + UUID().uuidString
        let config = SyntheticWorkspaceConfiguration(runID: id, reset: false)
        let root = try config.prepareRunRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let sibling = try SyntheticWorkspaceConfiguration(runID: id + "-target", reset: false).prepareRunRoot()
        defer { try? FileManager.default.removeItem(at: sibling) }
        try Data("safe".utf8).write(to: sibling.appendingPathComponent("marker"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("workspace.sqlite"), withDestinationURL: sibling.appendingPathComponent("marker"))
        XCTAssertThrowsError(try config.prepareRunRoot())
        XCTAssertThrowsError(try SyntheticWorkspaceConfiguration(runID: id, reset: true).prepareRunRoot())
        try FileManager.default.removeItem(at: root)
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: sibling)
        XCTAssertThrowsError(try SyntheticWorkspaceConfiguration(runID: id, reset: true).prepareRunRoot())
        XCTAssertEqual(try String(contentsOf: sibling.appendingPathComponent("marker"), encoding: .utf8), "safe")
    }

    func testSignedInInstallWorksWithoutSelectingFolder() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("nx026-newinstall-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storageManager = AccountStorageManager(rootDirectory: tempDir)
        let suite = "Next.Test.NewInstall." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bindingStore = ActiveBindingStore(defaults: defaults)
        let provider = AppGroupRepositoryProvider(storageManager: storageManager, bindingStore: bindingStore)
        do {
            _ = try await provider.repository()
            XCTFail("A fresh install must require sign-in")
        } catch is AccountBindingError {}
        let binding = WorkspaceBinding(subject: UUID(), workspaceId: try DomainID("new-account"))
        try bindingStore.saveBinding(binding)

        // Opening repository automatically sets up SQLite storage without selecting a folder bookmark
        let repo = try await provider.repository()
        let model = await RepositoryWorkspaceModel(repository: repo)
        await model.refresh()

        let snapshot = try await repo.snapshot()
        XCTAssertNotNil(snapshot)
        XCTAssertEqual(snapshot.binding, binding)

        // User can create a task directly without folder selection
        let success = await model.add(title: "Fresh Install Task", description: "Created in SQLite directly", projectID: nil)
        XCTAssertTrue(success)

        let afterSnapshot = try await repo.snapshot()
        XCTAssertTrue(afterSnapshot.taskProjections.contains { $0.content.title == "Fresh Install Task" })
    }
}

@MainActor private final class SyntheticServiceProbe: ObservableObject {}
