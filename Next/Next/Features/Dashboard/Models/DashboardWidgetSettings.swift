import Foundation
import Combine

enum DashboardWidgetType: String, CaseIterable, Identifiable, Codable, Sendable {
    case todayTimeline
    case focusTimer
    case nextUp
    case executionPulse
    case deadlineRadar
    case capacityGauge
    case projectDistribution
    case procrastinationHeatmap
    case vaultHealth
    case aiHub

    var id: String { rawValue }

    var title: String {
        switch self {
        case .todayTimeline: "Today Timeline"
        case .focusTimer: "Live Focus Timer"
        case .nextUp: "Next Up Task"
        case .executionPulse: "Execution Pulse"
        case .deadlineRadar: "Deadline Radar"
        case .capacityGauge: "Capacity Fill Gauge"
        case .projectDistribution: "Project Distribution"
        case .procrastinationHeatmap: "Procrastination Heatmap"
        case .vaultHealth: "Vault Health Card"
        case .aiHub: "AI Layer & Proposals"
        }
    }

    var iconName: String {
        switch self {
        case .todayTimeline: "calendar.day.timeline.left"
        case .focusTimer: "timer"
        case .nextUp: "bolt.fill"
        case .executionPulse: "chart.bar.fill"
        case .deadlineRadar: "clock.badge.exclamationmark"
        case .capacityGauge: "gauge.with.dots.needle.50percent"
        case .projectDistribution: "chart.pie.fill"
        case .procrastinationHeatmap: "flame.fill"
        case .vaultHealth: "shield.checkerboard"
        case .aiHub: "sparkles"
        }
    }
}

@MainActor
final class DashboardWidgetSettings: ObservableObject {
    @Published var enabledWidgets: Set<DashboardWidgetType> {
        didSet {
            saveToDefaults()
        }
    }

    private static let userDefaultsKey = "NextDashboardEnabledWidgets_v1"

    init() {
        #if DEBUG
        if LaunchQAHarness.isActive {
            self.enabledWidgets = Set(DashboardWidgetType.allCases)
            return
        }
        #endif

        if let data = UserDefaults.standard.data(forKey: Self.userDefaultsKey),
           let decoded = try? JSONDecoder().decode(Set<DashboardWidgetType>.self, from: data) {
            self.enabledWidgets = decoded
        } else {
            // Default: All Phase 1 & Phase 2 widgets enabled
            self.enabledWidgets = Set(DashboardWidgetType.allCases)
        }
    }

    func isEnabled(_ widget: DashboardWidgetType) -> Bool {
        enabledWidgets.contains(widget)
    }

    func toggle(_ widget: DashboardWidgetType) {
        if enabledWidgets.contains(widget) {
            enabledWidgets.remove(widget)
        } else {
            enabledWidgets.insert(widget)
        }
    }

    private func saveToDefaults() {
        if let encoded = try? JSONEncoder().encode(enabledWidgets) {
            UserDefaults.standard.set(encoded, forKey: Self.userDefaultsKey)
        }
    }
}
