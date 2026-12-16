import Foundation

/// UI identity is opaque and independent of a store, file or framework model.
struct TaskPresentationID: RawRepresentable, Hashable, Sendable, Identifiable {
    let rawValue: String
    var id: String { rawValue }
}
struct TaskRowValue: Identifiable, Equatable {
    let id: TaskPresentationID
    let projectID: TaskPresentationID?, parentID: TaskPresentationID?
    let title: String, description: String, projectTitle: String
    let completed: Bool
    let deadline: String?, priority: String?, effort: String?, recurrence: String?
    let isOverdue: Bool
    let sessions: [String]
    let blockedReason: String?
}
struct TaskProjectGroupValue: Identifiable, Equatable {
    let projectID: TaskPresentationID?
    var id: String { projectID?.rawValue ?? "inbox" }
    let title: String, palette: String?
    let blockedReason: String?
    let rows: [TaskRowValue]
}
/// A number alone means minutes. Keep sub-minute values from old records lossless.
enum TaskEffort {
    static func label(_ seconds: Int64) -> String {
        if seconds == 0 { return "0 min" }
        let parts = [(seconds / 3600, "h"), (seconds / 60 % 60, "m"), (seconds % 60, "s")]
        return parts.filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }.joined(separator: " ")
    }

    static func seconds(_ text: String) -> Int64? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let limit: Int64 = 9_007_199_254_740_991
        if let minutes = Int64(value), minutes > 0, minutes <= limit / 60 { return minutes * 60 }
        guard let match = value.wholeMatch(of: #/(?:([0-9]+)h)?\s*(?:([0-9]+)m)?\s*(?:([0-9]+)s)?/#) else { return nil }
        var total: Int64 = 0
        for (digits, scale) in [(match.1, Int64(3600)), (match.2, 60), (match.3, 1)] {
            guard let digits else { continue }
            guard let amount = Int64(digits), amount <= (limit - total) / scale else { return nil }
            total += amount * scale
        }
        return total > 0 ? total : nil
    }
}

struct TaskEditorValues: Equatable {
    var title = "", description = "", projectID = "", parentID = ""
    var deadlineKind = "none", deadline = "", priority = "", estimate = ""
    var tags = "", links = ""
}
struct TaskEditorDraft: Identifiable {
    let id: UUID
    let taskID: TaskPresentationID?
    let original: TaskEditorValues
    var values: TaskEditorValues
    let readOnlyReason: String?
    let recurrence: String?
    let sessions: [String]
    let recordedEffort: String
}
struct ProjectEditorDraft: Identifiable {
    let id: UUID
    let projectID: TaskPresentationID?
    let originalTitle: String, originalNotes: String, originalPalette: String
    var title: String, notes: String, palette: String
    let readOnlyReason: String?
}
struct TaskChoiceValue: Identifiable {
    let id: String, title: String
    let enabled: Bool
}
struct TaskActionConfirmation: Identifiable {
    let id: UUID
    let title: String
    let taskCount: Int, projectCount: Int, sessionCount: Int
    let effects: [String]
}
enum TaskEditorSaveResult {
    case failed, saved, review(TaskActionConfirmation)
}

struct TaskOutlineRow: Identifiable {
    let row: TaskRowValue
    let depth: Int
    let childCount: Int
    var id: TaskPresentationID { row.id }
}

/// Read-only diagnostic presentation; captured versions are not an old-content snapshot.
struct TaskActionInspectionValue {
    let immutablePayload: String
    let records: [TaskActionRecordInspectionValue]
}
struct TaskActionRecordInspectionValue: Identifiable {
    let id: TaskPresentationID
    let title: String
    let effect: String
    let proposedPatch: String
    let capturedConfirmedRevision: Int64?
    let capturedLocalVersion: Int64?
    let currentBase: String
}
