import XCTest
import SwiftUI
@testable import Next

final class MacMilestone1Tests: XCTestCase {
    func testColorsExist() {
        // Verify the color variables compile and can be instantiated
        let pressedCotton = Color.pressedCotton
        let linen = Color.linen
        let warmAlabaster = Color.warmAlabaster
        let steelBlue = Color.steelBlue
        
        XCTAssertNotNil(pressedCotton)
        XCTAssertNotNil(linen)
        XCTAssertNotNil(warmAlabaster)
        XCTAssertNotNil(steelBlue)
    }

    #if os(macOS)
    @MainActor
    func testColorsDynamicResolution() {
        let colors = [
            ("ThemePressedCotton", [
                "light": (r: 0.984314, g: 0.976471, b: 0.964706),
                "dark": (r: 0.137255, g: 0.121569, b: 0.113725)
            ]),
            ("ThemeLinen", [
                "light": (r: 0.937255, g: 0.917647, b: 0.894118),
                "dark": (r: 0.094118, g: 0.082353, b: 0.074510)
            ]),
            ("ThemeWarmAlabaster", [
                "light": (r: 0.968627, g: 0.949020, b: 0.921569),
                "dark": (r: 0.180392, g: 0.156863, b: 0.145098)
            ]),
            ("ThemeSteelBlue", [
                "light": (r: 0.356863, g: 0.478431, b: 0.549020),
                "dark": (r: 0.486275, g: 0.635294, b: 0.721569)
            ])
        ]
        
        for (name, expected) in colors {
            guard let nsColor = NSColor(named: name) else {
                XCTFail("Failed to load color: \(name)")
                continue
            }
            
            // Resolve Light Mode
            NSAppearance.current = NSAppearance(named: .aqua)
            guard let lightRGB = nsColor.usingColorSpace(.sRGB) else {
                XCTFail("Failed to convert \(name) to sRGB in light mode")
                continue
            }
            let lightR = Float(lightRGB.redComponent)
            let lightG = Float(lightRGB.greenComponent)
            let lightB = Float(lightRGB.blueComponent)
            
            // Resolve Dark Mode
            NSAppearance.current = NSAppearance(named: .darkAqua)
            guard let darkRGB = nsColor.usingColorSpace(.sRGB) else {
                XCTFail("Failed to convert \(name) to sRGB in dark mode")
                continue
            }
            let darkR = Float(darkRGB.redComponent)
            let darkG = Float(darkRGB.greenComponent)
            let darkB = Float(darkRGB.blueComponent)
            
            print("COLOR_VERIFY: \(name) | Light: R:\(lightR) G:\(lightG) B:\(lightB) | Dark: R:\(darkR) G:\(darkG) B:\(darkB)")
            
            let eps: Float = 0.002
            XCTAssertLessThanOrEqual(abs(lightR - Float(expected["light"]!.r)), eps, "\(name) Light Red mismatch")
            XCTAssertLessThanOrEqual(abs(lightG - Float(expected["light"]!.g)), eps, "\(name) Light Green mismatch")
            XCTAssertLessThanOrEqual(abs(lightB - Float(expected["light"]!.b)), eps, "\(name) Light Blue mismatch")
            
            XCTAssertLessThanOrEqual(abs(darkR - Float(expected["dark"]!.r)), eps, "\(name) Dark Red mismatch")
            XCTAssertLessThanOrEqual(abs(darkG - Float(expected["dark"]!.g)), eps, "\(name) Dark Green mismatch")
            XCTAssertLessThanOrEqual(abs(darkB - Float(expected["dark"]!.b)), eps, "\(name) Dark Blue mismatch")
        }
    }

    @MainActor
    func testMacViewsCompile() {
        let store = WorkspaceStore()
        let aiStore = AIWorkspaceStore()
        
        let sidebar = MacSidebarView(workspaceStore: store, selectedTab: .constant(.todo))
        let todo = MacTodoView(store: store)
        let schedule = MacScheduleView(workspaceStore: store)
        let inspector = MacAIInspectorView(store: store, aiWorkspaceStore: aiStore)
        let root = MacAppRootView()

        XCTAssertNotNil(sidebar)
        XCTAssertNotNil(todo)
        XCTAssertNotNil(schedule)
        XCTAssertNotNil(inspector)
        XCTAssertNotNil(root)
    }
    #endif
}
