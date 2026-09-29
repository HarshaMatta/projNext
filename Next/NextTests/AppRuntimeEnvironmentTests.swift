import XCTest
@testable import Next

final class AppRuntimeEnvironmentTests: XCTestCase {
    func testHostedTestRuntimeIsDetected() {
        XCTAssertTrue(AppRuntimeEnvironment.isHostedUnitTest)
    }
}
