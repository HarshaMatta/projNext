import XCTest

final class Phase1ScheduleUITests: XCTestCase {
    func testOverlappingCardsKeepTimeVisible() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--qa-state", "schedule", "--qa-tab", "schedule",
            "--qa-ai-unavailable", "--qa-disable-animations"
        ]
        app.launch()

        let twoDaySpan = app.buttons["2"]
        XCTAssertTrue(twoDaySpan.waitForExistence(timeout: 10))
        twoDaySpan.tap()

        for _ in 0..<3 where !app.staticTexts["Morning planning"].isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(app.staticTexts["Morning planning"].waitForExistence(timeout: 5))

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "phase1-ios-overlap"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
