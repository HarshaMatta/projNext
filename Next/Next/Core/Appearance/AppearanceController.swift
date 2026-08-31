import Combine
import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var symbolName: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon.stars"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@MainActor
final class AppearanceController: ObservableObject {
    static let storageKey = "Next.appearanceMode"
    static let locationStorageKey = "Next.locationTheme"

    public static private(set) var current: AppearanceController?

    @Published var mode: AppearanceMode {
        didSet {
            defaults.set(mode.rawValue, forKey: storageKey)
        }
    }

    @Published var locationTheme: LocationTheme {
        didSet {
            defaults.set(locationTheme.rawValue, forKey: locationStorageKey)
        }
    }

    /// Changes whenever the user explicitly applies a location theme. Views use
    /// this as an identity boundary so color tokens resolved during construction
    /// are rebuilt as well as environment-driven colors.
    @Published private(set) var themeRefreshID = UUID()

    @Published var isSettingsPresented = false

    var preferredColorScheme: ColorScheme? {
        mode.preferredColorScheme
    }

    private let defaults: UserDefaults
    private let storageKey: String
    private let locationStorageKey: String

    init(
        defaults: UserDefaults = .standard,
        storageKey: String = "Next.appearanceMode",
        locationStorageKey: String = "Next.locationTheme"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.locationStorageKey = locationStorageKey
        self.mode = Self.resolveMode(defaults: defaults, storageKey: storageKey)
        self.locationTheme = Self.resolveLocationTheme(defaults: defaults, storageKey: locationStorageKey)
        Self.current = self
    }

    func presentSettings() {
        isSettingsPresented = true
    }

    func applyLocationTheme(_ theme: LocationTheme) {
        locationTheme = theme
        themeRefreshID = UUID()
    }

    static func resolveMode(defaults: UserDefaults, storageKey: String = "Next.appearanceMode") -> AppearanceMode {
        guard
            let storedValue = defaults.string(forKey: storageKey),
            let mode = AppearanceMode(rawValue: storedValue)
        else {
            return .system
        }

        return mode
    }

    static func resolveLocationTheme(
        defaults: UserDefaults = .standard,
        storageKey: String = "Next.locationTheme"
    ) -> LocationTheme {
        guard
            let storedValue = defaults.string(forKey: storageKey),
            let theme = LocationTheme(rawValue: storedValue)
        else {
            return .cupertino
        }

        return theme
    }
}
