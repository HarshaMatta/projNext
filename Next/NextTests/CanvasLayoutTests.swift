import XCTest
@testable import Next

final class CanvasLayoutTests: XCTestCase {
    private let calendarMetrics = CalendarMetrics(hourHeight: 60, startHour: 0, endHour: 24)

    func testFixedMidnightToMidnightPositions() {
        let engine = TimelineLayoutEngine(visibleHours: Array(0...23), rowHeight: 72)
        let totalCanvasHeight = ScheduleTimelineLayoutMetrics.totalCanvasHeight
        
        let midnightInterval = TimeIntervalBlock(rawValue: "00:00-01:00")
        let midnightYOffset = engine.calculateYOffset(for: midnightInterval, totalCanvasHeight: totalCanvasHeight)
        XCTAssertEqual(midnightYOffset, 0.0, accuracy: 1e-5, "A task starting at 00:00 should have a yOffset of 0")
        
        let noonInterval = TimeIntervalBlock(rawValue: "12:00-13:00")
        let noonYOffset = engine.calculateYOffset(for: noonInterval, totalCanvasHeight: totalCanvasHeight)
        let expectedNoonYOffset = totalCanvasHeight * 0.5
        XCTAssertEqual(noonYOffset, expectedNoonYOffset, accuracy: 1e-5, "A task starting at 12:00 PM should match exactly the midpoint (50%) of the canvas height")
    }
    
    func testEvenHorizontalSplits() {
        let engine = TimelineLayoutEngine(visibleHours: Array(0...23), rowHeight: 72)
        let totalCanvasHeight = ScheduleTimelineLayoutMetrics.totalCanvasHeight
        
        let block1 = ScheduleBlock(
            id: "task-1",
            title: "Task 1",
            interval: TimeIntervalBlock(rawValue: "10:00-11:00"),
            palette: .none,
            isCompleted: false,
            isGhost: false
        )
        let block2 = ScheduleBlock(
            id: "task-2",
            title: "Task 2",
            interval: TimeIntervalBlock(rawValue: "10:00-11:00"),
            palette: .none,
            isCompleted: false,
            isGhost: false
        )
        
        let layouts = engine.layoutParameters(for: [block1, block2], totalCanvasHeight: totalCanvasHeight)
        
        guard let layout1 = layouts[block1.id], let layout2 = layouts[block2.id] else {
            XCTFail("Layout parameters must be calculated for both blocks")
            return
        }
        
        XCTAssertEqual(layout1.activeColumnCount, 2)
        XCTAssertEqual(layout2.activeColumnCount, 2)
        XCTAssertEqual(layout1.width(in: 300), 150, accuracy: 1e-5)
        XCTAssertEqual(layout2.width(in: 300), 150, accuracy: 1e-5)
        
        let columns = [layout1.columnIndex, layout2.columnIndex].sorted()
        XCTAssertEqual(columns, [0, 1])
        let offsets = [layout1.xOffset(in: 300), layout2.xOffset(in: 300)].sorted()
        XCTAssertEqual(offsets[0], 0, accuracy: 1e-5)
        XCTAssertEqual(offsets[1], 150, accuracy: 1e-5)
    }

    func testCalendarMoveSnapsThroughCalendarMetrics() {
        let original = TimeIntervalBlock(rawValue: "09:00-10:00")

        let moved = CalendarEventAdjustment.moved(
            original,
            by: 28,
            metrics: calendarMetrics,
            snapIntervalMinutes: 15
        )

        XCTAssertEqual(moved.rawValue, "09:30-10:30")
        XCTAssertEqual(
            calendarMetrics.yPosition(forMinute: moved.startHour * 60 + moved.startMinute),
            calendarMetrics.yPosition(for: 9.5),
            accuracy: 1e-5
        )
    }

    func testCalendarResizeHandlesSnapStartAndEndIndependently() {
        let original = TimeIntervalBlock(rawValue: "09:00-10:00")

        let resizedStart = CalendarEventAdjustment.resizedFromStart(
            original,
            by: 16,
            metrics: calendarMetrics,
            snapIntervalMinutes: 15
        )
        let resizedEnd = CalendarEventAdjustment.resizedFromEnd(
            original,
            by: -16,
            metrics: calendarMetrics,
            snapIntervalMinutes: 15
        )

        XCTAssertEqual(resizedStart.rawValue, "09:15-10:00")
        XCTAssertEqual(resizedEnd.rawValue, "09:00-09:45")
    }

    func testCalendarAdjustmentsStayInsideVisibleDayAndKeepMinimumDuration() {
        let early = TimeIntervalBlock(rawValue: "00:00-01:00")
        let short = TimeIntervalBlock(rawValue: "12:00-12:15")

        let moved = CalendarEventAdjustment.moved(
            early,
            by: -500,
            metrics: calendarMetrics,
            snapIntervalMinutes: 15
        )
        let resized = CalendarEventAdjustment.resizedFromEnd(
            short,
            by: -500,
            metrics: calendarMetrics,
            snapIntervalMinutes: 15
        )

        XCTAssertEqual(moved.rawValue, "00:00-01:00")
        XCTAssertEqual(resized.rawValue, "12:00-12:15")
    }
}
