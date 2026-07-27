import XCTest
@testable import Next

final class AvailabilityModelTests: XCTestCase {
    func testFreeTimeWindowsDefaultWorkHoursAndLunch() {
        let availability = AvailabilityModel(
            workStartHour: 9,
            workEndHour: 17,
            lunchStartHour: 12,
            lunchDurationMinutes: 60
        )

        // With no existing task blocks, free windows should be 09:00-12:00 and 13:00-17:00
        let windows = availability.freeTimeWindows(existingBlocks: [])
        XCTAssertEqual(windows.count, 2)
        XCTAssertEqual(windows[0].start, 9 * 60)
        XCTAssertEqual(windows[0].end, 12 * 60)
        XCTAssertEqual(windows[1].start, 13 * 60)
        XCTAssertEqual(windows[1].end, 17 * 60)
    }

    func testFreeTimeWindowsSubtractsExistingTaskBlocks() {
        let availability = AvailabilityModel(
            workStartHour: 9,
            workEndHour: 17,
            lunchStartHour: 12,
            lunchDurationMinutes: 60
        )

        let existingBlock = ScheduleBlock(
            id: "task-1",
            title: "Morning Meeting",
            interval: TimeIntervalBlock(startHour: 9, startMinute: 30, endHour: 10, endMinute: 30),
            palette: .matcha,
            isCompleted: false,
            isGhost: false
        )

        let windows = availability.freeTimeWindows(existingBlocks: [existingBlock])
        // Expected free slots: 09:00-09:30, 10:30-12:00, 13:00-17:00
        XCTAssertEqual(windows.count, 3)
        XCTAssertEqual(windows[0].start, 9 * 60)
        XCTAssertEqual(windows[0].end, 9 * 60 + 30)
        XCTAssertEqual(windows[1].start, 10 * 60 + 30)
        XCTAssertEqual(windows[1].end, 12 * 60)
        XCTAssertEqual(windows[2].start, 13 * 60)
        XCTAssertEqual(windows[2].end, 17 * 60)
    }

    func testVaultSettingsRoundTripAndProtectedBuffer() throws {
        let root = try makeTemporaryDirectory()
        let model = AvailabilityModel(
            workStartHour: 8, workStartMinute: 30, workEndHour: 18,
            lunchStartHour: 12, lunchDurationMinutes: 45,
            activeWeekdayIndexes: [2, 3, 4, 5, 6], bufferMinutes: 15,
            protectedWindows: [.init(startMinutes: 15 * 60, endMinutes: 16 * 60)],
            defaultTimeZoneIdentifier: "America/New_York"
        )
        let url = root.appendingPathComponent(VaultAvailabilitySettingsStore.relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try VaultAvailabilitySettingsStore.encoded(model).write(to: url, atomically: true, encoding: .utf8)

        let loaded = try VaultAvailabilitySettingsStore.load(from: root)
        XCTAssertEqual(loaded, model)
        XCTAssertFalse(loaded.freeTimeWindows(existingBlocks: []).contains { $0.start < 15 * 60 && $0.end > 16 * 60 })
    }
}
