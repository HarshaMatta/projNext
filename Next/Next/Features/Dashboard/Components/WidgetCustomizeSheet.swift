import SwiftUI

struct WidgetCustomizeSheet: View {
    @ObservedObject var settings: DashboardWidgetSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Dashboard Widgets") {
                    ForEach(DashboardWidgetType.allCases) { widget in
                        Toggle(isOn: Binding(
                            get: { settings.isEnabled(widget) },
                            set: { _ in settings.toggle(widget) }
                        )) {
                            Label(widget.title, systemImage: widget.iconName)
                        }
                    }
                }
            }
            .navigationTitle("Customize Dashboard")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
        .frame(minWidth: 320, minHeight: 400)
    }
}
