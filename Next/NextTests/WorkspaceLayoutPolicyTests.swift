import XCTest
@testable import Next

final class WorkspaceLayoutPolicyTests: XCTestCase {
    func testPhoneAlwaysUsesPhoneWorkspace() {
        XCTAssertEqual(WorkspaceLayoutPolicy.resolve(platform: .phone, width: 1_400), .phone)
    }

    func testTabletUsesDesktopWorkspaceAtEveryWidth() {
        XCTAssertEqual(WorkspaceLayoutPolicy.resolve(platform: .tablet, width: 500), .tabletNarrow)
        XCTAssertEqual(WorkspaceLayoutPolicy.resolve(platform: .tablet, width: 834), .tabletRegular)
        XCTAssertEqual(WorkspaceLayoutPolicy.resolve(platform: .tablet, width: 1_194), .tabletWide)

        for width: CGFloat in [320, 700, 1_024, 1_366] {
            XCTAssertTrue(WorkspaceLayoutPolicy.resolve(platform: .tablet, width: width).usesDesktopWorkspace)
        }
    }

    func testMacCollapsesInspectorBelowWideThreshold() {
        XCTAssertEqual(WorkspaceLayoutPolicy.resolve(platform: .mac, width: 840), .macCompact)
        XCTAssertFalse(WorkspaceLayoutPolicy.resolve(platform: .mac, width: 840).keepsInspectorVisible)
        XCTAssertEqual(WorkspaceLayoutPolicy.resolve(platform: .mac, width: 1_200), .macDesktop)
        XCTAssertTrue(WorkspaceLayoutPolicy.resolve(platform: .mac, width: 1_200).keepsInspectorVisible)
    }

    func testInvalidTabletWidthFallsBackToRegular() {
        XCTAssertEqual(WorkspaceLayoutPolicy.resolve(platform: .tablet, width: 0), .tabletRegular)
        XCTAssertEqual(WorkspaceLayoutPolicy.resolve(platform: .tablet, width: .infinity), .tabletRegular)
    }
}
