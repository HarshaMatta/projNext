import SwiftUI

enum WidgetDesignTokens {
    static let accentTerracottaHex = "#C1652E"

    static func background(for scheme: ColorScheme) -> Color {
        Color(hex: scheme == .dark ? "#211F1B" : "#F7F1E4")
    }

    static func primaryText(for scheme: ColorScheme) -> Color {
        Color(hex: scheme == .dark ? "#F5EFE3" : "#2B2A28")
    }

    static func mutedText(for scheme: ColorScheme) -> Color {
        Color(hex: scheme == .dark ? "#B8B0A2" : "#746F64")
    }

    static func pillBackground(for scheme: ColorScheme) -> Color {
        Color(hex: scheme == .dark ? "#3A352E" : "#EBE4D3")
    }

    static func categoryColor(light: String, dark: String, scheme: ColorScheme) -> Color {
        Color(hex: scheme == .dark ? dark : light)
    }

    static let accentTerracotta = Color(hex: accentTerracottaHex)
}

extension Color {
    init(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        var rgb: UInt64 = 0
        Scanner(string: value).scanHexInt64(&rgb)
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}
