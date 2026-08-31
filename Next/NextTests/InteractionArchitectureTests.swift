import XCTest
@testable import Next

final class InteractionArchitectureTests: XCTestCase {
    func testTimelineGestureGateRejectsTapSizedMovement() {
        XCTAssertFalse(TimelineGestureArbitrator.isActivated(CGSize(width: 9.9, height: 0)))
        XCTAssertTrue(TimelineGestureArbitrator.isActivated(CGSize(width: 0, height: 10)))
    }

    func testTimelineGestureGateAllowsEitherAxis() {
        XCTAssertTrue(TimelineGestureArbitrator.isActivated(CGSize(width: -12, height: 1)))
    }

    func testTimelineGestureClassifiesVerticalMovement() {
        XCTAssertTrue(TimelineGestureArbitrator.isVerticalDrag(CGSize(width: 3, height: 10)))
        XCTAssertFalse(TimelineGestureArbitrator.isVerticalDrag(CGSize(width: 10, height: 3)))
    }

    func testTimelineSnappingUsesFifteenMinuteGrid() {
        let slot = ScheduleTimelineLayoutMetrics.fifteenMinPoints
        XCTAssertEqual(TimelineGestureArbitrator.snappedOffset(for: slot * 1.4), slot)
        XCTAssertEqual(TimelineGestureArbitrator.snappedOffset(for: slot * 1.6), slot * 2)
    }

    func testDefensiveFiniteDimensionNormalization() {
        XCTAssertEqual(CGFloat.nan.finiteNonNegative(fallback: 44), 44)
        XCTAssertEqual(CGFloat.infinity.finiteNonNegative(fallback: 44), 44)
        XCTAssertEqual(CGFloat(-4).finiteNonNegative(fallback: 44), 0)
        XCTAssertEqual(CGFloat(44).finiteNonNegative(fallback: 12), 44)
    }
}
