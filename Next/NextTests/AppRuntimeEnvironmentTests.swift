import XCTest
import NextCore
@testable import Next

final class AppRuntimeEnvironmentTests: XCTestCase {
    func testHostedDetectionDoesNotChangeNormalAppLaunch() {
        XCTAssertFalse(AppRuntimeEnvironment.isHostedUnitTest(environment: [:]))
        XCTAssertTrue(AppRuntimeEnvironment.isHostedUnitTest(environment: ["XCTestConfigurationFilePath": "/tmp/synthetic.xctestconfiguration"]))
    }

    func testHostedDefaultResolverCannotRestoreAnAppUserBookmark() {
        XCTAssertTrue(AppRuntimeEnvironment.isHostedUnitTest)
        XCTAssertThrowsError(try UserDefaultsBookmarkResolver().resolvedVaultURL()) { error in
            XCTAssertEqual(error as? VaultBookmarkError, .missingBookmark)
        }
    }

    func testHostedDefaultConversationStoreIsEmptyAndIndependent() {
        let first = AIConversationStore()
        let second = AIConversationStore()
        XCTAssertTrue(first.loadConversations().isEmpty)
        XCTAssertTrue(second.loadConversations().isEmpty)
    }

    @MainActor
    func testHostedWidgetCoordinatorStillPersistsAnInjectedSnapshot() throws {
        let root = try makeTemporaryDirectory()
        let snapshotStore = WidgetSnapshotStore(fileURL: root.appendingPathComponent("snapshot.json"))
        let state = WorkspaceStore()
        let task = try makeTask(rawLine: "- [ ] Synthetic widget task", fileURL: root.appendingPathComponent("General.tasks.md"))
        state.applyOptimisticTasks([task])
        AppWidgetSnapshotCoordinator(store: snapshotStore).refresh(state: state)
        let snapshot = try XCTUnwrap(snapshotStore.read())
        XCTAssertTrue(snapshot.categories.contains { $0.id == "general" })
    }
}
