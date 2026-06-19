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

    func testInvalidGeometryReturnsNil() {
        XCTAssertNil(TimelineLayoutEngine(visibleHours: [], rowHeight: 72).resolveDrop(yOffset: 0))
        XCTAssertNil(TimelineLayoutEngine(visibleHours: [9], rowHeight: 0).resolveDrop(yOffset: 0))
    }
}
