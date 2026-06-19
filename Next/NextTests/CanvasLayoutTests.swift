import XCTest
@testable import Next

final class CanvasLayoutTests: XCTestCase {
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
        
        XCTAssertEqual(layout1.widthFactor, 0.5, accuracy: 1e-5, "Task 1 should receive a width factor of exactly 0.5")
        XCTAssertEqual(layout2.widthFactor, 0.5, accuracy: 1e-5, "Task 2 should receive a width factor of exactly 0.5")
        
        // Assert that one of the blocks gets offset factor 0.0 and the other gets 0.5
        let offsets = [layout1.xOffsetFactor, layout2.xOffsetFactor].sorted()
        XCTAssertEqual(offsets[0], 0.0, accuracy: 1e-5, "The first block should be positioned at offset factor 0.0")
        XCTAssertEqual(offsets[1], 0.5, accuracy: 1e-5, "The second block should be positioned at offset factor 0.5")
    }
}
