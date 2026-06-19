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

    @Published var mode: AppearanceMode {
        didSet {
            defaults.set(mode.rawValue, forKey: storageKey)
        }
    }

    @Published var isSettingsPresented = false

    var preferredColorScheme: ColorScheme? {
        mode.preferredColorScheme
    }

    private let defaults: UserDefaults
    private let storageKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = "Next.appearanceMode") {
        self.defaults = defaults
        self.storageKey = storageKey
        self.mode = Self.resolveMode(defaults: defaults, storageKey: storageKey)
    }

    func presentSettings() {
        isSettingsPresented = true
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
}
