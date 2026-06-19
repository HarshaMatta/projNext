import SwiftUI
import XCTest
@testable import Next

@MainActor
final class AppearanceControllerTests: XCTestCase {
    func testDefaultsToSystemModeWhenNothingStored() {
        let (defaults, storageKey) = makeDefaults()
        let controller = AppearanceController(defaults: defaults, storageKey: storageKey)

        XCTAssertEqual(controller.mode, .system)
        XCTAssertNil(controller.preferredColorScheme)
    }

    func testRestoresPersistedModeFromDefaults() {
        let (defaults, storageKey) = makeDefaults()
        defaults.set(AppearanceMode.dark.rawValue, forKey: storageKey)

        let controller = AppearanceController(defaults: defaults, storageKey: storageKey)

        XCTAssertEqual(controller.mode, .dark)
        XCTAssertEqual(controller.preferredColorScheme, .dark)
    }

    func testChangingModePersistsAndUpdatesResolvedScheme() {
        let (defaults, storageKey) = makeDefaults()
        let controller = AppearanceController(defaults: defaults, storageKey: storageKey)

        controller.mode = .light

        XCTAssertEqual(defaults.string(forKey: storageKey), AppearanceMode.light.rawValue)
        XCTAssertEqual(AppearanceController.resolveMode(defaults: defaults, storageKey: storageKey), .light)
        XCTAssertEqual(controller.preferredColorScheme, .light)
    }

    private func makeDefaults(file: StaticString = #filePath, line: UInt = #line) -> (UserDefaults, String) {
        let suiteName = "AppearanceControllerTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated UserDefaults suite", file: file, line: line)
            fatalError("Unable to create isolated UserDefaults suite")
        }

        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }

        return (defaults, "test.appearanceMode")
    }
}
