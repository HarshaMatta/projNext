import XCTest
@testable import Next

final class TimelineLayoutEngineTests: XCTestCase {
    func testResolvesExactPixelOffsetsAcrossCommonRowHeights() {
        let cases: [(name: String, rowHeight: CGFloat, yOffset: CGFloat, expectedHour: Int, expectedMinute: Int, expectedWindow: String)] = [
            ("iPhone", 72, 0, 9, 0, "09:00-09:15"),
            ("iPad split", 84, 126, 10, 30, "10:30-10:45"),
            ("macOS", 60, 225, 12, 45, "12:45-13:00")
        ]

        for testCase in cases {
            let engine = TimelineLayoutEngine(visibleHours: Array(9...17), rowHeight: testCase.rowHeight, minuteGranularity: 15)
            let resolution = engine.resolveDrop(yOffset: testCase.yOffset)

            XCTAssertEqual(resolution?.hour, testCase.expectedHour, "Hour mismatch for \(testCase.name)")
            XCTAssertEqual(resolution?.minute, testCase.expectedMinute, "Minute mismatch for \(testCase.name)")
            XCTAssertEqual(resolution?.timeWindow, testCase.expectedWindow, "Window mismatch for \(testCase.name)")
        }
    }

    func testClampsAboveAndBelowTimelineBounds() {
        let engine = TimelineLayoutEngine(visibleHours: Array(9...17), rowHeight: 72, minuteGranularity: 15)

        XCTAssertEqual(engine.resolveDrop(yOffset: -200), TimelineDropResolution(hour: 9, minute: 0, timeWindow: "09:00-09:15"))
        XCTAssertEqual(engine.resolveDrop(yOffset: 10_000), TimelineDropResolution(hour: 17, minute: 45, timeWindow: "17:45-18:00"))
    }

    func testMinuteGranularityControlsRounding() {
        let engine = TimelineLayoutEngine(visibleHours: Array(0...23), rowHeight: 120, minuteGranularity: 5)

        let resolution = engine.resolveDrop(yOffset: 63)

        XCTAssertEqual(resolution?.hour, 0)
        XCTAssertEqual(resolution?.minute, 30)
        XCTAssertEqual(resolution?.timeWindow, "00:30-00:35")
    }

    func testLateDayDropEndsAtDayBoundaryWithoutZeroDuration() {
        let engine = TimelineLayoutEngine(visibleHours: Array(0...23), rowHeight: 60, minuteGranularity: 15)

        let resolution = engine.resolveDrop(yOffset: ScheduleTimelineLayoutMetrics.totalCanvasHeight - 1)

        XCTAssertEqual(resolution?.timeWindow, "23:45-24:00")
        XCTAssertNotEqual(resolution?.timeWindow, "23:45-23:45")
    }

    func testInvalidGeometryReturnsNil() {
        XCTAssertNil(TimelineLayoutEngine(visibleHours: [], rowHeight: 72).resolveDrop(yOffset: 0))
        XCTAssertNil(TimelineLayoutEngine(visibleHours: [9], rowHeight: 0).resolveDrop(yOffset: 0))
    }

    func testSortsAndAssignsColumnsWithinTransitiveOverlapGroup() throws {
        let engine = TimelineLayoutEngine(visibleHours: Array(0...23), rowHeight: 52)
        let first = ScheduleBlock(
            id: "first",
            title: "First",
            interval: TimeIntervalBlock(rawValue: "15:00-16:00"),
            palette: .none,
            isCompleted: false,
            isGhost: false
        )
        let second = ScheduleBlock(
            id: "second",
            title: "Second",
            interval: TimeIntervalBlock(rawValue: "15:30-16:30"),
            palette: .none,
            isCompleted: false,
            isGhost: false
        )
        let third = ScheduleBlock(
            id: "third",
            title: "Third",
            interval: TimeIntervalBlock(rawValue: "16:00-17:00"),
            palette: .none,
            isCompleted: false,
            isGhost: false
        )

        XCTAssertEqual(engine.sortedBlocks([third, second, first]).map(\.id), ["first", "second", "third"])

        let layouts = engine.layoutParameters(for: [third, second, first], totalCanvasHeight: 1_248)
        let firstLayout = try XCTUnwrap(layouts[first.id])
        let secondLayout = try XCTUnwrap(layouts[second.id])
        let thirdLayout = try XCTUnwrap(layouts[third.id])

        XCTAssertEqual(firstLayout.columnIndex, 0)
        XCTAssertEqual(secondLayout.columnIndex, 1)
        XCTAssertEqual(thirdLayout.columnIndex, 0)
        XCTAssertEqual(Set(layouts.values.map(\.activeColumnCount)), [2])
        XCTAssertEqual(firstLayout.width(in: 320), 160)
        XCTAssertEqual(secondLayout.xOffset(in: 320), 160)
    }

    func testNonOverlappingEventsUseFullAvailableWidth() throws {
        let engine = TimelineLayoutEngine(visibleHours: Array(0...23), rowHeight: 52)
        let first = ScheduleBlock(
            id: "first",
            title: "First",
            interval: TimeIntervalBlock(rawValue: "15:00-16:00"),
            palette: .none,
            isCompleted: false,
            isGhost: false
        )
        let second = ScheduleBlock(
            id: "second",
            title: "Second",
            interval: TimeIntervalBlock(rawValue: "16:00-17:00"),
            palette: .none,
            isCompleted: false,
            isGhost: false
        )

        let layouts = engine.layoutParameters(for: [second, first], totalCanvasHeight: 1_248)

        XCTAssertEqual(try XCTUnwrap(layouts[first.id]).width(in: 320), 320)
        XCTAssertEqual(try XCTUnwrap(layouts[second.id]).width(in: 320), 320)
    }

    func testFourOverlappingEventsUseFourNarrowColumns() throws {
        let engine = TimelineLayoutEngine(visibleHours: Array(0...23), rowHeight: 52)
        let blocks = (0..<4).map { index in
            ScheduleBlock(
                id: "overlap-\(index)",
                title: "Overlap \(index)",
                interval: TimeIntervalBlock(rawValue: "09:00-10:00"),
                palette: .none,
                isCompleted: false,
                isGhost: false
            )
        }

        let layouts = engine.layoutParameters(for: blocks, totalCanvasHeight: 1_248)

        XCTAssertEqual(Set(layouts.values.map(\.activeColumnCount)), [4])
        XCTAssertEqual(Set(layouts.values.map { $0.width(in: 320) }), [80])
    }
}
