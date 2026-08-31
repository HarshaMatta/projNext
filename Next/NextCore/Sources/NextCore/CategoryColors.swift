import Foundation

public enum CategoryColors {
    public struct Pair: Codable, Equatable, Sendable {
        public let light: String
        public let dark: String

        public init(light: String, dark: String) {
            self.light = light
            self.dark = dark
        }
    }

    public static let fallback = Pair(light: "#D8D2C5", dark: "#5B574F")

    public static func pair(for paletteIdentifier: String?) -> Pair {
        switch normalized(paletteIdentifier) {
        case "matcha": Pair(light: "#76946C", dark: "#617D59")
        case "terracotta": Pair(light: "#D67347", dark: "#B2523B")
        case "slate": Pair(light: "#6B8294", dark: "#54697A")
        case "warmsand": Pair(light: "#C2A678", dark: "#9C855E")
        case "dustyrose": Pair(light: "#C77D8A", dark: "#A96370")
        case "indigoiris": Pair(light: "#827DC7", dark: "#6963A9")
        default: fallback
        }
    }

    public static func lightHex(for paletteIdentifier: String?) -> String {
        pair(for: paletteIdentifier).light
    }

    public static func darkHex(for paletteIdentifier: String?) -> String {
        pair(for: paletteIdentifier).dark
    }

    private static func normalized(_ value: String?) -> String {
        (value ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
    }
}

public enum WidgetCategoryID {
    public static func make(from title: String) -> String {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.caseInsensitiveCompare("General") == .orderedSame ||
            normalized.caseInsensitiveCompare("Inbox") == .orderedSame {
            return "general"
        }
        let scalars = normalized
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .unicodeScalars
        var result = ""
        var needsSeparator = false
        for scalar in scalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                if needsSeparator, !result.isEmpty { result.append("-") }
                result.unicodeScalars.append(scalar)
                needsSeparator = false
            } else {
                needsSeparator = true
            }
        }
        return result.isEmpty ? "general" : result
    }
}
