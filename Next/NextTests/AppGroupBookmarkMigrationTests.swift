import XCTest
@testable import Next

final class AppGroupBookmarkMigrationTests: XCTestCase {
    func testMigrationCopiesFromStandardToAppGroupAndDeletesFromStandard() throws {
        let standard = try XCTUnwrap(UserDefaults(suiteName: "test.standard.\(UUID().uuidString)"))
        let appGroup = try XCTUnwrap(UserDefaults(suiteName: "test.appgroup.\(UUID().uuidString)"))
        defer {
            standard.removePersistentDomain(forName: standard.description)
            appGroup.removePersistentDomain(forName: appGroup.description)
        }

        let dummyData = "testBookmarkData".data(using: .utf8)!
        let key = "Next.vaultBookmarkData"
        standard.set(dummyData, forKey: key)

        AppGroupBookmarkMigration.migrateIfNeeded(
            standardDefaults: standard,
            appGroupDefaults: appGroup,
            key: key
        )

        XCTAssertEqual(appGroup.data(forKey: key), dummyData)
        XCTAssertNil(standard.data(forKey: key))
    }

    func testMigrationDoesNothingWhenStandardIsEmpty() throws {
        let standard = try XCTUnwrap(UserDefaults(suiteName: "test.standard.\(UUID().uuidString)"))
        let appGroup = try XCTUnwrap(UserDefaults(suiteName: "test.appgroup.\(UUID().uuidString)"))
        defer {
            standard.removePersistentDomain(forName: standard.description)
            appGroup.removePersistentDomain(forName: appGroup.description)
        }

        let key = "Next.vaultBookmarkData"
        AppGroupBookmarkMigration.migrateIfNeeded(
            standardDefaults: standard,
            appGroupDefaults: appGroup,
            key: key
        )

        XCTAssertNil(appGroup.data(forKey: key))
        XCTAssertNil(standard.data(forKey: key))
    }

    func testMigrationRetainsStandardWhenAppGroupIsNil() throws {
        let standard = try XCTUnwrap(UserDefaults(suiteName: "test.standard.\(UUID().uuidString)"))
        defer {
            standard.removePersistentDomain(forName: standard.description)
        }

        let dummyData = "testBookmarkData".data(using: .utf8)!
        let key = "Next.vaultBookmarkData"
        standard.set(dummyData, forKey: key)

        AppGroupBookmarkMigration.migrateIfNeeded(
            standardDefaults: standard,
            appGroupDefaults: nil,
            key: key
        )

        XCTAssertEqual(standard.data(forKey: key), dummyData)
    }
}
