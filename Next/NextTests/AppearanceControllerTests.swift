import SwiftUI
import XCTest
#if os(macOS)
import AppKit
#endif
@testable import Next

@MainActor
final class AppearanceControllerTests: XCTestCase {
    func testDefaultsToSystemModeWhenNothingStored() {
        let (defaults, storageKey) = makeDefaults()
        let controller = AppearanceController(defaults: defaults, storageKey: storageKey)

        XCTAssertEqual(controller.mode, .system)
        XCTAssertNil(controller.preferredColorScheme)
    }

    func testRestoresPersistedModeFromDefaults() {
        let (defaults, storageKey) = makeDefaults()
        defaults.set(AppearanceMode.dark.rawValue, forKey: storageKey)

        let controller = AppearanceController(defaults: defaults, storageKey: storageKey)

        XCTAssertEqual(controller.mode, .dark)
        XCTAssertEqual(controller.preferredColorScheme, .dark)
    }

    func testChangingModePersistsAndUpdatesResolvedScheme() {
        let (defaults, storageKey) = makeDefaults()
        let controller = AppearanceController(defaults: defaults, storageKey: storageKey)

        controller.mode = .light

        XCTAssertEqual(defaults.string(forKey: storageKey), AppearanceMode.light.rawValue)
        XCTAssertEqual(AppearanceController.resolveMode(defaults: defaults, storageKey: storageKey), .light)
        XCTAssertEqual(controller.preferredColorScheme, .light)
    }

    func testDefaultsToCupertinoLocationThemeWhenNothingStored() {
        let (defaults, storageKey) = makeDefaults()
        let locationKey = "test.locationTheme"
        let controller = AppearanceController(defaults: defaults, storageKey: storageKey, locationStorageKey: locationKey)

        XCTAssertEqual(controller.locationTheme, .cupertino)
    }

    func testRestoresPersistedLocationThemeFromDefaults() {
        let (defaults, storageKey) = makeDefaults()
        let locationKey = "test.locationTheme"
        defaults.set(LocationTheme.london.rawValue, forKey: locationKey)

        let controller = AppearanceController(defaults: defaults, storageKey: storageKey, locationStorageKey: locationKey)

        XCTAssertEqual(controller.locationTheme, .london)
        XCTAssertEqual(controller.locationTheme.displayName, "London")
        XCTAssertEqual(controller.locationTheme.palette.projectColors.count, 6)
    }

    func testLocationThemeProjectPalettes() {
        for theme in LocationTheme.allCases {
            XCTAssertEqual(theme.palette.projectColors.count, 6, "Every theme must have exactly 6 index-stable project colors")
        }

        XCTAssertEqual(LocationTheme.cupertino.palette.projectColors[0].name, "Matcha Mist")
        XCTAssertEqual(LocationTheme.chapelHill.palette.projectColors[2].name, "University Blue")
        XCTAssertEqual(LocationTheme.london.palette.projectColors[0].name, "Racing Green")
        XCTAssertEqual(LocationTheme.hyderabad.palette.projectColors[1].name, "Biryani Saffron")
    }

    func testApplyingLocationThemePersistsSelectionAndRefreshesViewIdentity() {
        let (defaults, storageKey) = makeDefaults()
        let locationKey = "test.locationTheme"
        let controller = AppearanceController(defaults: defaults, storageKey: storageKey, locationStorageKey: locationKey)
        let initialRefreshID = controller.themeRefreshID

        controller.applyLocationTheme(.hyderabad)

        XCTAssertEqual(controller.locationTheme, .hyderabad)
        XCTAssertEqual(defaults.string(forKey: locationKey), LocationTheme.hyderabad.rawValue)
        XCTAssertNotEqual(controller.themeRefreshID, initialRefreshID)
    }

    func testEveryLocationProvidesCompleteLightAndDarkSemanticTokens() {
        for theme in LocationTheme.allCases {
            for scheme in [ColorScheme.light, .dark] {
                let tokens = theme.themeTokens(for: scheme)
                XCTAssertNotEqual(tokens.canvas, 0, "\(theme) \(scheme) needs a canvas")
                XCTAssertNotEqual(tokens.surface, 0, "\(theme) \(scheme) needs a surface")
                XCTAssertNotEqual(tokens.inkPrimary, 0, "\(theme) \(scheme) needs primary ink")
                XCTAssertNotEqual(tokens.line, 0, "\(theme) \(scheme) needs a border")
                XCTAssertNotEqual(tokens.accent, 0, "\(theme) \(scheme) needs an accent")
            }
        }
    }

    func testDarkThemesUseCharcoalFoundationWithLocationTint() {
        let canvases = LocationTheme.allCases.map { $0.themeTokens(for: .dark).canvas }

        XCTAssertTrue(canvases.allSatisfy { $0 < 0x404040 })
        XCTAssertEqual(Set(canvases).count, LocationTheme.allCases.count)
        XCTAssertTrue(LocationTheme.allCases.allSatisfy {
            $0.themeTokens(for: .dark).inkPrimary > 0xC0C0C0
        })
    }

    func testPaperThemeUsesTheAppliedDarkLocationTokens() {
        let (defaults, storageKey) = makeDefaults()
        let locationKey = "test.locationTheme"
        let controller = AppearanceController(defaults: defaults, storageKey: storageKey, locationStorageKey: locationKey)
        controller.applyLocationTheme(.chapelHill)
        controller.mode = .dark

        XCTAssertEqual(PaperTheme.tokens, LocationTheme.chapelHill.themeTokens(for: .dark))
    }

    #if os(macOS)
    func testPaperThemeDynamicColorsFollowLocalAppearanceWithoutGlobalOverride() throws {
        let (defaults, storageKey) = makeDefaults()
        let locationKey = "test.locationTheme.dynamic"
        let controller = AppearanceController(defaults: defaults, storageKey: storageKey, locationStorageKey: locationKey)
        controller.applyLocationTheme(.cupertino)
        controller.mode = .light

        let lightAppearance = try XCTUnwrap(NSAppearance(named: .aqua))
        let darkAppearance = try XCTUnwrap(NSAppearance(named: .darkAqua))
        let canvas = NSColor(PaperTheme.canvas)
        let ink = NSColor(PaperTheme.ink)

        var lightCanvasRed: CGFloat = 0
        var darkCanvasRed: CGFloat = 0
        var lightInkRed: CGFloat = 0
        var darkInkRed: CGFloat = 0

        lightAppearance.performAsCurrentDrawingAppearance {
            let resolvedCanvas = canvas.usingColorSpace(.sRGB)
            let resolvedInk = ink.usingColorSpace(.sRGB)
            lightCanvasRed = resolvedCanvas?.redComponent ?? -1
            lightInkRed = resolvedInk?.redComponent ?? -1
        }
        darkAppearance.performAsCurrentDrawingAppearance {
            let resolvedCanvas = canvas.usingColorSpace(.sRGB)
            let resolvedInk = ink.usingColorSpace(.sRGB)
            darkCanvasRed = resolvedCanvas?.redComponent ?? -1
            darkInkRed = resolvedInk?.redComponent ?? -1
        }

        XCTAssertGreaterThan(lightCanvasRed, 0.8)
        XCTAssertLessThan(darkCanvasRed, 0.2)
        XCTAssertLessThan(lightInkRed, 0.2)
        XCTAssertGreaterThan(darkInkRed, 0.8)
    }
    #endif

    private func makeDefaults(file: StaticString = #filePath, line: UInt = #line) -> (UserDefaults, String) {
        let suiteName = "AppearanceControllerTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated UserDefaults suite", file: file, line: line)
            fatalError("Unable to create isolated UserDefaults suite")
        }

        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suiteName)
        }

        return (defaults, "test.appearanceMode")
    }
}
