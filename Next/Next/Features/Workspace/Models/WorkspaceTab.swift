import Foundation

enum WorkspaceTab: String, CaseIterable, Identifiable {
    case todo
    case schedule
    case ai

    var id: String { rawValue }

    var title: String {
        switch self {
        case .todo: "To-do"
        case .schedule: "Schedule"
        case .ai: "AI Chat"
        }
    }

    var icon: String {
        switch self {
        case .todo: "checklist"
        case .schedule: "calendar"
        case .ai: "text.bubble"
        }
    }
}
