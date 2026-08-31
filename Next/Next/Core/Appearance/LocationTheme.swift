import SwiftUI

// MARK: - Color(hex:) convenience

extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - Project color slot

/// One of the six fixed slots in ProjectPalettePicker.
/// Slot position (0...5) is stable across themes.
struct ProjectColor: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let color: Color

    init(id: UUID = UUID(), name: String, color: Color) {
        self.id = id
        self.name = name
        self.color = color
    }
}

// MARK: - Palette

/// Full token set for one location theme: canvas, surface, ink, the
/// signature accent, and the six-slot project palette.
struct PaperPalette: Sendable {
    let canvas: Color
    let surface: Color
    let ink: Color
    let accent: Color          // "starred" signature color for this theme
    let projectColors: [ProjectColor]  // always 6, index-stable across themes
}

/// The complete semantic color contract consumed by the app.  Values are stored
/// as sRGB hex so location themes can be tested without rendering SwiftUI views.
struct PaperThemeTokens: Equatable, Sendable {
    let canvas: UInt32
    let surface: UInt32
    let surfaceMuted: UInt32
    let surfaceElevated: UInt32
    let surfaceOverlay: UInt32
    let surfaceEditor: UInt32
    let surfaceSelected: UInt32
    let inkPrimary: UInt32
    let inkSecondary: UInt32
    let inkMuted: UInt32
    let inkSubtle: UInt32
    let line: UInt32
    let softLine: UInt32
    let emphasisLine: UInt32
    let accent: UInt32
    let success: UInt32
    let warning: UInt32
    let warningSurface: UInt32
    let sidebarShade: UInt32
    let destructive: UInt32
    let destructiveStroke: UInt32
}

// MARK: - LocationTheme

enum LocationTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case cupertino
    case chapelHill
    case london
    case hyderabad

    var id: String { rawValue }

    /// Shown in the Settings "Environment" / "Color Theme" picker.
    var displayName: String {
        switch self {
        case .cupertino:  return "Cupertino"
        case .chapelHill: return "Chapel Hill"
        case .london:     return "London"
        case .hyderabad:  return "Hyderabad"
        }
    }

    /// Short line for the settings row, under the name.
    var tagline: String {
        switch self {
        case .cupertino:  return "Default"
        case .chapelHill: return "University Blue"
        case .london:     return "Overcast"
        case .hyderabad:  return "Nizami gold"
        }
    }

    var palette: PaperPalette {
        switch self {

        // MARK: Cupertino (default — original design system)
        case .cupertino:
            return PaperPalette(
                canvas:  Color(hex: 0xF4EFEA),   // Warm Alabaster
                surface: Color(hex: 0xFAF8F5),   // Pressed Cotton
                ink:     Color(hex: 0x2C2A29),   // Charcoal Walnut
                accent:  Color(hex: 0x8A9E71),   // Matcha Mist
                projectColors: [
                    ProjectColor(name: "Matcha Mist",   color: Color(hex: 0x8A9E71)),
                    ProjectColor(name: "Terracotta",    color: Color(hex: 0xC97C4C)),
                    ProjectColor(name: "Slate Blue",    color: Color(hex: 0x5F7A94)),
                    ProjectColor(name: "Khaki Tan",     color: Color(hex: 0xC4AC80)),
                    ProjectColor(name: "Dusty Mauve",   color: Color(hex: 0xC07690)),
                    ProjectColor(name: "Periwinkle",    color: Color(hex: 0x8073C9)),
                ]
            )

        // MARK: Chapel Hill (University Blue)
        case .chapelHill:
            return PaperPalette(
                canvas:  Color(hex: 0xE7EFF5),   // pale University-blue wash
                surface: Color(hex: 0xF2F7FA),
                ink:     Color(hex: 0x263442),   // navy-leaning charcoal
                accent:  Color(hex: 0x4E8FC0),   // University Blue
                projectColors: [
                    ProjectColor(name: "Carolina Blue",       color: Color(hex: 0x4B9CD3)),
                    ProjectColor(name: "Kenan Navy",          color: Color(hex: 0x1D4F91)),
                    ProjectColor(name: "University Blue",     color: Color(hex: 0x78B9E1)),
                    ProjectColor(name: "Old Well Slate",      color: Color(hex: 0x4E7894)),
                    ProjectColor(name: "Dogwood Sky",         color: Color(hex: 0x8EC5E3)),
                    ProjectColor(name: "Carolina Indigo",     color: Color(hex: 0x405E8C)),
                ]
            )

        // MARK: London (overcast neutral, racing green + postbox red)
        case .london:
            return PaperPalette(
                canvas:  Color(hex: 0xE8E9EB),   // true neutral, barely cool
                surface: Color(hex: 0xF2F3F4),
                ink:     Color(hex: 0x292C30),
                accent:  Color(hex: 0x1B4332),   // British Racing Green
                projectColors: [
                    ProjectColor(name: "Racing Green",   color: Color(hex: 0x1B4332)),
                    ProjectColor(name: "Postbox Red",    color: Color(hex: 0xA13A2E)),
                    ProjectColor(name: "Thames Fog",     color: Color(hex: 0x4C6485)),
                    ProjectColor(name: "Portland Stone", color: Color(hex: 0xBFAE8C)),
                    ProjectColor(name: "Tudor Rose",     color: Color(hex: 0xAD6A82)),
                    ProjectColor(name: "Royal Plum",     color: Color(hex: 0x756B9E)),
                ]
            )

        // MARK: Hyderabad (Nizami grandeur, pearl + gold)
        case .hyderabad:
            return PaperPalette(
                canvas:  Color(hex: 0xFBF1E8),   // warm pearl-rose
                surface: Color(hex: 0xFFF9F0),
                ink:     Color(hex: 0x3D2430),   // deep maroon, not brown
                accent:  Color(hex: 0xC9962F),   // Golconda gold
                projectColors: [
                    ProjectColor(name: "Paan Leaf",          color: Color(hex: 0x4F7A52)),
                    ProjectColor(name: "Biryani Saffron",    color: Color(hex: 0xE2963D)),
                    ProjectColor(name: "Hussain Sagar Teal", color: Color(hex: 0x2F6B6E)),
                    ProjectColor(name: "Charminar Granite",  color: Color(hex: 0xA99B87)),
                    ProjectColor(name: "Gulabi Pearl",       color: Color(hex: 0xC2477A)),
                    ProjectColor(name: "Golconda Amethyst",  color: Color(hex: 0x7A4B9E)),
                ]
            )
        }
    }

    /// Slot index helper for ProjectPalette (0...5).
    func projectColor(for palette: ProjectPalette) -> Color? {
        let index: Int? = switch palette {
        case .matcha: 0
        case .terracotta: 1
        case .slate: 2
        case .warmSand: 3
        case .dustyRose: 4
        case .indigoIris: 5
        case .none: nil
        }

        guard let index, index < self.palette.projectColors.count else { return nil }
        return self.palette.projectColors[index].color
    }

    func themeTokens(for colorScheme: ColorScheme) -> PaperThemeTokens {
        colorScheme == .dark ? darkThemeTokens : lightThemeTokens
    }

    private var lightThemeTokens: PaperThemeTokens {
        switch self {
        case .cupertino:
            PaperThemeTokens(canvas: 0xF4EFEA, surface: 0xFAF8F5, surfaceMuted: 0xF3EEE8, surfaceElevated: 0xFFFDFC, surfaceOverlay: 0xF7F2ED, surfaceEditor: 0xFFFCF8, surfaceSelected: 0xE5EBD9, inkPrimary: 0x2C2A29, inkSecondary: 0x5E5955, inkMuted: 0x7B746E, inkSubtle: 0x9C958D, line: 0xD9D1C8, softLine: 0xE9E2DA, emphasisLine: 0xC6BDB2, accent: 0x8A9E71, success: 0xDCEAD9, warning: 0x9A5A3A, warningSurface: 0xF6E4D9, sidebarShade: 0xEEE7DF, destructive: 0xB84D45, destructiveStroke: 0xD9A29D)
        case .chapelHill:
            PaperThemeTokens(canvas: 0xE7F0F7, surface: 0xFAFDFF, surfaceMuted: 0xEEF6FB, surfaceElevated: 0xFFFFFF, surfaceOverlay: 0xF5FAFD, surfaceEditor: 0xFFFFFF, surfaceSelected: 0xDCEEF9, inkPrimary: 0x17324D, inkSecondary: 0x42617A, inkMuted: 0x668097, inkSubtle: 0x8CA4B7, line: 0xC5D9E6, softLine: 0xDCEAF2, emphasisLine: 0xA8C7D9, accent: 0x4B9CD3, success: 0xD8ECDC, warning: 0x9A573D, warningSurface: 0xF6E4DC, sidebarShade: 0xDFEAF2, destructive: 0xB6504D, destructiveStroke: 0xDDA4A0)
        case .london:
            PaperThemeTokens(canvas: 0xE9ECEE, surface: 0xFBFCFC, surfaceMuted: 0xF1F3F4, surfaceElevated: 0xFFFFFF, surfaceOverlay: 0xF6F8F8, surfaceEditor: 0xFFFFFF, surfaceSelected: 0xDCE9E2, inkPrimary: 0x202D38, inkSecondary: 0x4E5C66, inkMuted: 0x71808A, inkSubtle: 0x94A0A8, line: 0xCDD5D8, softLine: 0xE0E6E7, emphasisLine: 0xB4C0C3, accent: 0x1B4332, success: 0xD8EADB, warning: 0x96533E, warningSurface: 0xF2E1DA, sidebarShade: 0xE2E6E7, destructive: 0xA13A2E, destructiveStroke: 0xD8A19B)
        case .hyderabad:
            PaperThemeTokens(canvas: 0xFBF1E8, surface: 0xFFF9F0, surfaceMuted: 0xFBEFE3, surfaceElevated: 0xFFFDFC, surfaceOverlay: 0xFCF5EC, surfaceEditor: 0xFFFDFC, surfaceSelected: 0xF7E7C7, inkPrimary: 0x3D2430, inkSecondary: 0x694858, inkMuted: 0x8B6B76, inkSubtle: 0xAC9098, line: 0xE5D1BF, softLine: 0xF0E1D2, emphasisLine: 0xD4B99C, accent: 0xC9962F, success: 0xDEE9D8, warning: 0xA85B3D, warningSurface: 0xF8DFD1, sidebarShade: 0xF5E7DC, destructive: 0xB64F4A, destructiveStroke: 0xDDA5A0)
        }
    }

    private var darkThemeTokens: PaperThemeTokens {
        let accent = lightThemeTokens.accent
        return PaperThemeTokens(
            canvas: Self.blend(base: 0x1E1E1E, accent: accent, opacity: 0.12),
            surface: Self.blend(base: 0x242424, accent: accent, opacity: 0.12),
            surfaceMuted: Self.blend(base: 0x292929, accent: accent, opacity: 0.12),
            surfaceElevated: Self.blend(base: 0x2E2E2E, accent: accent, opacity: 0.12),
            surfaceOverlay: Self.blend(base: 0x333333, accent: accent, opacity: 0.12),
            surfaceEditor: Self.blend(base: 0x202020, accent: accent, opacity: 0.12),
            surfaceSelected: Self.blend(base: 0x3B3B3B, accent: accent, opacity: 0.20),
            inkPrimary: 0xF4F6F8,
            inkSecondary: 0xC7CDD3,
            inkMuted: 0x9DA7B0,
            inkSubtle: 0x77828C,
            line: Self.blend(base: 0x515151, accent: accent, opacity: 0.18),
            softLine: Self.blend(base: 0x3E3E3E, accent: accent, opacity: 0.16),
            emphasisLine: Self.blend(base: 0x69727B, accent: accent, opacity: 0.20),
            accent: accent,
            success: 0x244B38,
            warning: 0xE2A07F,
            warningSurface: Self.blend(base: 0x332722, accent: 0xA85B3D, opacity: 0.34),
            sidebarShade: Self.blend(base: 0x191919, accent: accent, opacity: 0.10),
            destructive: 0xE07670,
            destructiveStroke: 0x8E4A47
        )
    }

    private static func blend(base: UInt32, accent: UInt32, opacity: Double) -> UInt32 {
        func channel(_ value: UInt32, _ shift: UInt32) -> Double { Double((value >> shift) & 0xFF) }
        func mixed(_ shift: UInt32) -> UInt32 {
            UInt32((channel(base, shift) * (1 - opacity) + channel(accent, shift) * opacity).rounded())
        }
        return (mixed(16) << 16) | (mixed(8) << 8) | mixed(0)
    }
}

// MARK: - Environment injection

private struct PaperPaletteKey: EnvironmentKey {
    static let defaultValue: PaperPalette = LocationTheme.cupertino.palette
}

extension EnvironmentValues {
    var paperPalette: PaperPalette {
        get { self[PaperPaletteKey.self] }
        set { self[PaperPaletteKey.self] = newValue }
    }
}

/// Drop this near the root of the view tree (e.g. in NextApp / root WindowGroup).
struct LocationThemeInjector: ViewModifier {
    @AppStorage("Next.locationTheme") private var storedTheme: LocationTheme = .cupertino

    func body(content: Content) -> some View {
        content
            .id(storedTheme.rawValue)
            .environment(\.paperPalette, storedTheme.palette)
    }
}

extension View {
    func locationThemed() -> some View {
        modifier(LocationThemeInjector())
    }
}
