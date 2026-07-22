import SwiftUI

/// Compatibility wrapper for legacy call sites. All settings now share `SettingsSheet`.
struct AppearanceSettingsView: View {
    var body: some View {
        SettingsSheet()
    }
}
