import NextCore
import SwiftUI
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

enum PaperTheme {
    #if os(macOS)
    static let cornerRadius: CGFloat = 10
    #else
    static let cornerRadius: CGFloat = 14
    #endif
    static let borderWidth: CGFloat = 0.5
    static let proposalCornerRadius: CGFloat = 14
    static let controlCornerRadius: CGFloat = 9
    static let proposalAccentWidth: CGFloat = 3
    static let sidebarInsetShadowRadius: CGFloat = 6

    static func isolatedLocationTheme(for route: RepositoryLaunchRoute) -> LocationTheme? {
        #if DEBUG
        if case .synthetic = route { return .cupertino }
        #endif
        return nil
    }
    private static var usesSyntheticAppearance: Bool {
        isolatedLocationTheme(for: RepositoryLaunchRoute.select(arguments: ProcessInfo.processInfo.arguments,
            environment: ProcessInfo.processInfo.environment)) != nil
    }
    private static var activeLocationTheme: LocationTheme {
        if usesSyntheticAppearance { return .cupertino }
        return AppearanceController.current?.locationTheme ?? AppearanceController.resolveLocationTheme()
    }

    private static var activeColorScheme: ColorScheme {
        switch usesSyntheticAppearance ? .system : (AppearanceController.current?.mode ?? .system) {
        case .light: return .light
        case .dark: return .dark
        case .system:
            #if os(macOS)
            let appearance = NSApp?.effectiveAppearance
            return appearance?.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
            #elseif canImport(UIKit)
            return UITraitCollection.current.userInterfaceStyle == .dark ? .dark : .light
            #else
            return .light
            #endif
        }
    }

    static var tokens: PaperThemeTokens {
        activeLocationTheme.themeTokens(for: activeColorScheme)
    }

    static var canvas: Color { Color(hex: tokens.canvas) }
    static var surface: Color { Color(hex: tokens.surface) }
    static var surfaceMuted: Color { Color(hex: tokens.surfaceMuted) }
    static var surfaceElevated: Color { Color(hex: tokens.surfaceElevated) }
    static var surfaceOverlay: Color { Color(hex: tokens.surfaceOverlay) }
    static var surfaceEditor: Color { Color(hex: tokens.surfaceEditor) }
    static var surfaceAccentSelected: Color { Color(hex: tokens.surfaceSelected) }
    static var ink: Color { Color(hex: tokens.inkPrimary) }
    static var graphite: Color { Color(hex: tokens.inkSecondary) }
    static var inkMuted: Color { Color(hex: tokens.inkMuted) }
    static var inkSubtle: Color { Color(hex: tokens.inkSubtle) }
    static var inkFaint: Color { Color(hex: tokens.inkSubtle) }
    static var disabledInk: Color { Color(hex: tokens.inkMuted) }
    static var selectionAccent: Color { Color(hex: tokens.accent) }
    static var accentProposed: Color { Color(hex: tokens.accent) }
    static var line: Color { Color(hex: tokens.line) }
    static var softLine: Color { Color(hex: tokens.softLine) }
    static var emphasisLine: Color { Color(hex: tokens.emphasisLine) }
    static var shadow: Color { .black.opacity(activeColorScheme == .dark ? 0.32 : 0.10) }
    static var surfaceSuccess: Color { Color(hex: tokens.success) }
    static var warning: Color { Color(hex: tokens.warning) }
    static var warningSurface: Color { Color(hex: tokens.warningSurface) }
    static var sidebarShade: Color { Color(hex: tokens.sidebarShade) }
    static var destructive: Color { Color(hex: tokens.destructive) }
    static var destructiveStroke: Color { Color(hex: tokens.destructiveStroke) }

    // Compatibility names are semantic aliases, not independent asset colors.
    static var matcha: Color { selectionAccent }
    static var pressedCotton: Color { surfaceMuted }
    static var linen: Color { surfaceElevated }
    static var warmAlabaster: Color { ink }
    static var steelBlue: Color { selectionAccent }

    static func color(for palette: ProjectPalette, isLight: Bool) -> Color {
        if palette == .none {
            return PaperTheme.surfaceMuted
        }
        if let locationColor = activeLocationTheme.projectColor(for: palette) {
            return locationColor
        }
        return PaperTheme.selectionAccent
    }
}

extension Color {
    static var canvas: Color { PaperTheme.canvas }
    static var surface: Color { PaperTheme.surface }
    static var inkPrimary: Color { PaperTheme.ink }
    static var inkSecondary: Color { PaperTheme.graphite }
    static var inkMuted: Color { PaperTheme.inkMuted }
    static var inkSubtle: Color { PaperTheme.inkSubtle }
    static var inkFaint: Color { PaperTheme.inkFaint }
    static var disabledForeground: Color { PaperTheme.disabledInk }
    static var matcha: Color { PaperTheme.matcha }
    static var selectionAccent: Color { PaperTheme.selectionAccent }
    static var accentProposed: Color { PaperTheme.accentProposed }
    // Kept as an alias for existing non-selection decorative uses.
    static var accentPill: Color { PaperTheme.selectionAccent }
    static var line: Color { PaperTheme.line }
    static var softLine: Color { PaperTheme.softLine }
    static var emphasisLine: Color { PaperTheme.emphasisLine }
    static var shadow: Color { PaperTheme.shadow }
    static var surfaceMuted: Color { PaperTheme.surfaceMuted }
    static var surfaceElevated: Color { PaperTheme.surfaceElevated }
    static var surfaceOverlay: Color { PaperTheme.surfaceOverlay }
    static var surfaceEditor: Color { PaperTheme.surfaceEditor }
    static var surfaceAccentSelected: Color { PaperTheme.surfaceAccentSelected }
    static var surfaceSuccess: Color { PaperTheme.surfaceSuccess }
    static var warning: Color { PaperTheme.warning }
    static var warningSurface: Color { PaperTheme.warningSurface }
    static var sidebarShade: Color { PaperTheme.sidebarShade }
    static var destructive: Color { PaperTheme.destructive }
    static var destructiveStroke: Color { PaperTheme.destructiveStroke }
    static var pressedCotton: Color { PaperTheme.pressedCotton }
    static var linen: Color { PaperTheme.linen }
    static var warmAlabaster: Color { PaperTheme.warmAlabaster }
    static var steelBlue: Color { PaperTheme.steelBlue }

    static func color(for palette: ProjectPalette, isLight: Bool) -> Color {
        PaperTheme.color(for: palette, isLight: isLight)
    }
}

extension Font {
    static func literarySerif(_ size: CGFloat, weight: Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    static func editorialSans(_ size: CGFloat, weight: Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    static func organicMono(_ size: CGFloat, weight: Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

struct PaperAccessibilityPolicy: Equatable {
    let reduceTransparency: Bool
    let increasedContrast: Bool
    let showBorders: Bool

    var usesSolidBacking: Bool { reduceTransparency }
    var strengthensSeparation: Bool { increasedContrast || showBorders }

    func borderWidth(base: CGFloat) -> CGFloat {
        if showBorders { return max(base, 1.25) }
        if increasedContrast || reduceTransparency { return max(base, 0.9) }
        return base
    }
}

private struct PaperSurfaceModifier: ViewModifier {
    let fill: Color
    let stroke: Color
    let shadow: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var showBorders

    private var policy: PaperAccessibilityPolicy {
        PaperAccessibilityPolicy(
            reduceTransparency: reduceTransparency,
            increasedContrast: contrast == .increased,
            showBorders: showBorders
        )
    }

    func body(content: Content) -> some View {
        content
            .background(fill)
            .background(policy.usesSolidBacking ? PaperTheme.canvas : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: PaperTheme.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: PaperTheme.cornerRadius, style: .continuous)
                    .stroke(
                        policy.strengthensSeparation ? PaperTheme.emphasisLine : stroke,
                        lineWidth: policy.borderWidth(base: PaperTheme.borderWidth)
                    )
                    // This is only a visual border. Let controls inside a paper surface
                    // receive touches on iOS instead of having the overlay intercept them.
                    .allowsHitTesting(false)
            )
            .shadow(color: shadow ? PaperTheme.shadow : .clear, radius: 2, x: 0, y: 1)
    }
}

private struct PaperControlBorderModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let stroke: Color
    let baseWidth: CGFloat

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var showBorders

    func body(content: Content) -> some View {
        let policy = PaperAccessibilityPolicy(
            reduceTransparency: reduceTransparency,
            increasedContrast: contrast == .increased,
            showBorders: showBorders
        )

        content.overlay(
            shape.strokeBorder(
                policy.strengthensSeparation ? PaperTheme.emphasisLine : stroke,
                lineWidth: policy.borderWidth(base: baseWidth)
            )
            // Keep the decorative border out of the responder chain.
            .allowsHitTesting(false)
        )
    }
}

extension View {
    func paperSurface(
        fill: Color = PaperTheme.surface,
        stroke: Color = PaperTheme.line,
        shadow: Bool = false
    ) -> some View {
        modifier(PaperSurfaceModifier(fill: fill, stroke: stroke, shadow: shadow))
    }

    func paperCardStyle() -> some View {
        paperSurface(shadow: true)
    }

    func paperControlBorder<S: InsettableShape>(
        _ shape: S,
        stroke: Color = PaperTheme.emphasisLine,
        lineWidth: CGFloat = PaperTheme.borderWidth
    ) -> some View {
        modifier(PaperControlBorderModifier(shape: shape, stroke: stroke, baseWidth: lineWidth))
    }
}
