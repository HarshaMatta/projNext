import SwiftUI

enum PaperTheme {
    #if os(macOS)
    static let cornerRadius: CGFloat = 10
    #else
    static let cornerRadius: CGFloat = 14
    #endif
    static let borderWidth: CGFloat = 0.5
    static let canvas = Color("ThemeCanvas")
    static let surface = Color("ThemeSurface")
    static let ink = Color("ThemeInkPrimary")
    static let graphite = Color("ThemeInkSecondary")
    static let inkMuted = Color("ThemeInkMuted")
    static let inkSubtle = Color("ThemeInkSubtle")
    static let inkFaint = Color("ThemeInkFaint")
    static let disabledInk = Color("ThemeDisabledForeground")
    static let matcha = Color("ThemeMatcha")
    /// The sole accent for selected navigation and controls in both paper themes.
    static let selectionAccent = Color("ThemeAccentPill")
    static let line = Color("ThemeLine")
    static let softLine = Color("ThemeSoftLine")
    static let emphasisLine = Color("ThemeEmphasisLine")
    static let shadow = Color("ThemeShadow")
    static let surfaceMuted = Color("ThemeSurfaceMuted")
    static let surfaceElevated = Color("ThemeSurfaceElevated")
    static let surfaceOverlay = Color("ThemeSurfaceOverlay")
    static let surfaceEditor = Color("ThemeSurfaceEditor")
    static let surfaceAccentSelected = Color("ThemeSurfaceAccentSelected")
    static let surfaceSuccess = Color("ThemeSurfaceSuccess")
    static let destructive = Color("ThemeDestructive")
    static let destructiveStroke = Color("ThemeDestructiveStroke")
    static let pressedCotton = Color("ThemePressedCotton")
    static let linen = Color("ThemeLinen")
    static let warmAlabaster = Color("ThemeWarmAlabaster")
    static let steelBlue = Color("ThemeSteelBlue")
    private static func color(fromHex hex: String) -> Color {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if hexSanitized.hasPrefix("#") {
            hexSanitized.remove(at: hexSanitized.startIndex)
        }
        var rgbValue: UInt64 = 0
        Scanner(string: hexSanitized).scanHexInt64(&rgbValue)
        let red = Double((rgbValue & 0xFF0000) >> 16) / 255.0
        let green = Double((rgbValue & 0x00FF00) >> 8) / 255.0
        let blue = Double(rgbValue & 0x0000FF) / 255.0
        return Color(red: red, green: green, blue: blue)
    }

    private static func hexStrings(for palette: ProjectPalette) -> (light: String, dark: String) {
        switch palette {
        case .matcha:
            return ("#76946C", "#617D59")
        case .terracotta:
            return ("#D67347", "#B2523B")
        case .slate:
            return ("#6B8294", "#54697A")
        case .warmSand:
            return ("#C2A678", "#9C855E")
        case .dustyRose:
            return ("#C77D8A", "#A96370")
        case .indigoIris:
            return ("#827DC7", "#6963A9")
        case .none:
            return ("#F2F2F2", "#2C2C2C")
        }
    }

    static func color(for palette: ProjectPalette, isLight: Bool) -> Color {
        if palette == .none {
            return PaperTheme.surfaceMuted
        }
        let pairs = hexStrings(for: palette)
        return color(fromHex: isLight ? pairs.light : pairs.dark)
    }
}

extension Color {
    static let canvas = PaperTheme.canvas
    static let surface = PaperTheme.surface
    static let inkPrimary = PaperTheme.ink
    static let inkSecondary = PaperTheme.graphite
    static let inkMuted = PaperTheme.inkMuted
    static let inkSubtle = PaperTheme.inkSubtle
    static let inkFaint = PaperTheme.inkFaint
    static let disabledForeground = PaperTheme.disabledInk
    static let matcha = PaperTheme.matcha
    static let selectionAccent = PaperTheme.selectionAccent
    // Kept as an alias for existing non-selection decorative uses.
    static let accentPill = PaperTheme.selectionAccent
    static let surfaceMuted = PaperTheme.surfaceMuted
    static let surfaceElevated = PaperTheme.surfaceElevated
    static let surfaceOverlay = PaperTheme.surfaceOverlay
    static let surfaceEditor = PaperTheme.surfaceEditor
    static let surfaceAccentSelected = PaperTheme.surfaceAccentSelected
    static let surfaceSuccess = PaperTheme.surfaceSuccess
    static let destructive = PaperTheme.destructive
    static let destructiveStroke = PaperTheme.destructiveStroke
    static let pressedCotton = PaperTheme.pressedCotton
    static let linen = PaperTheme.linen
    static let warmAlabaster = PaperTheme.warmAlabaster
    static let steelBlue = PaperTheme.steelBlue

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
