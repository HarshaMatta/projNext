import SwiftUI
import NextDomain

struct ProjectDatesEditor: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var project: ProjectProjection
    @State private var start: String
    @State private var target: String

    init(model: RepositoryWorkspaceModel, project: ProjectProjection) {
        self.model = model
        _project = State(initialValue: project)
        _start = State(initialValue: project.content.planning?.start?.rawValue ?? "")
        _target = State(initialValue: project.content.planning?.target?.rawValue ?? "")
    }

    private var revised: ProjectProjection? {
        guard let current = model.snapshot?.projectProjections.first(where: { $0.id == project.id }),
              current.localVersion != project.localVersion, model.recordBlockReason(project.id) == nil else { return nil }
        return current
    }

    private var dates: ProjectDates? {
        let a = start.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = target.trimmingCharacters(in: .whitespacesAndNewlines)
        return try? ProjectDates(start: a.isEmpty ? nil : DateOnly(a), target: b.isEmpty ? nil : DateOnly(b))
    }

    var body: some View {
        Form {
            Text("Project dates").font(.headline)
            TextField("Start (YYYY-MM-DD)", text: $start).accessibilityIdentifier("project-start-input")
            TextField("Target (YYYY-MM-DD)", text: $target).accessibilityIdentifier("project-target-input")
            if dates == nil { Text("Enter valid calendar dates. The target must be on or after the start.").foregroundStyle(.red) }
            if let revised {
                Text("Saved dates changed. Start: \(revised.content.planning?.start?.rawValue ?? "None"). Target: \(revised.content.planning?.target?.rawValue ?? "None").")
                    .foregroundStyle(.orange)
                Button("Review saved dates and keep draft") { project = revised }
            }
            if model.accountWorkspace && project.content.planning == nil {
                Text("Sync with the updated account service before editing project dates.").foregroundStyle(.secondary)
            }
            if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save dates") {
                    guard let dates else { return }
                    Task { if await model.saveProjectDates(dates, for: project) { dismiss() } }
                }.keyboardShortcut(.defaultAction)
                    .disabled(dates == nil || revised != nil || model.isBusy || project.confirmedRevision == nil || (model.accountWorkspace && project.content.planning == nil))
                    .accessibilityIdentifier("project-save-dates")
            }
        }.formStyle(.grouped)
        #if os(macOS)
        .frame(minWidth: 410, minHeight: 250)
        #endif
    }
}

struct TicketPlanningEditor: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var task: TaskProjection
    @State private var state: WorkState
    @State private var effort: String

    init(model: RepositoryWorkspaceModel, task: TaskProjection) {
        self.model = model
        _task = State(initialValue: task)
        let planning = task.content.ticketPlanning
        _state = State(initialValue: planning.state)
        _effort = State(initialValue: (planning.state == .completed ? planning.creditSeconds : planning.remainingSeconds).map(TaskEffort.label) ?? "")
    }

    private var revised: TaskProjection? {
        guard let current = model.tasks.first(where: { $0.id == task.id }),
              current.localVersion != task.localVersion, model.blockReason(current) == nil else { return nil }
        return current
    }

    private var updated: TicketPlanning? {
        let input = effort.trimmingCharacters(in: .whitespacesAndNewlines)
        let seconds = ["0", "0 min", "0m"].contains(input) ? 0 : TaskEffort.seconds(input)
        guard seconds != nil || input.isEmpty else { return nil }
        let prior = task.content.ticketPlanning
        if prior.state == .completed {
            guard let seconds else { return nil }
            return try? prior.correctedCredit(seconds)
        }
        return try? TicketPlanning(state: state, remainingSeconds: seconds, creditSeconds: prior.creditSeconds, creditBasis: prior.creditBasis)
    }

    var body: some View {
        Form {
            Text(task.content.title).font(.headline)
            if state != .completed {
                Picker("Status", selection: $state) {
                    ForEach([WorkState.backlog, .todo, .inProgress], id: \.self) { Text($0.label).tag($0) }
                }.accessibilityIdentifier("project-work-state")
            }
            TextField(state == .completed ? "Completed effort" : "Remaining effort", text: $effort)
                .accessibilityIdentifier("project-ticket-effort")
            Text(state == .completed ? "Enter an effort such as 45m or 1h 30m. Zero is allowed."
                                      : "Leave blank for unknown remaining effort. The original estimate is kept.").font(.caption)
            if updated == nil && !effort.isEmpty { Text("Enter a valid effort.").foregroundStyle(.red) }
            if let revised {
                let saved = revised.content.ticketPlanning
                if revised.content.status == task.content.status {
                    Text("The saved ticket is now \(saved.state.label). Saved effort: \((saved.state == .completed ? saved.creditSeconds : saved.remainingSeconds).map(TaskEffort.label) ?? "Unknown").")
                        .foregroundStyle(.orange)
                    Button("Review saved effort and keep draft") { task = revised }
                } else {
                    Text("The ticket was completed or reopened elsewhere. Close this editor and review its new state before editing effort.")
                        .foregroundStyle(.orange)
                }
            }
            if model.accountWorkspace && task.content.planning == nil {
                Text("Sync with the updated account service before editing work state or effort.").foregroundStyle(.secondary)
            }
            if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let updated else { return }
                    Task { if await model.saveTicketPlanning(updated, for: task) { dismiss() } }
                }.keyboardShortcut(.defaultAction)
                    .disabled(updated == nil || revised != nil || model.isBusy || model.blockReason(task) != nil || (model.accountWorkspace && task.content.planning == nil))
                    .accessibilityIdentifier("project-save-planning")
            }
        }.formStyle(.grouped)
        #if os(macOS)
        .frame(minWidth: 410, minHeight: 280)
        #endif
    }
}
