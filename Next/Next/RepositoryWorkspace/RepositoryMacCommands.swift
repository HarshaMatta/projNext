#if os(macOS)
import SwiftUI
import NextDomain

struct RepositoryCommandActions {
    let capture: () -> Void
    let edit: (() -> Void)?
    let toggle: (() -> Void)?
    var undo: (() -> Void)? = nil
    var quickPlan: (() -> Void)? = nil
}

private struct RepositoryCommandsKey: FocusedValueKey {
    typealias Value = RepositoryCommandActions
}

extension FocusedValues {
    var repositoryCommands: RepositoryCommandActions? {
        get { self[RepositoryCommandsKey.self] }
        set { self[RepositoryCommandsKey.self] = newValue }
    }
}

struct RepositoryMacCommands: Commands {
    @FocusedValue(\.repositoryCommands) private var actions
    var body: some Commands {
        CommandMenu("Inbox") {
            Button("Capture Task") { actions?.capture() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Edit Selected Task") { actions?.edit?() }
                .disabled(actions?.edit == nil)
            Button("Complete or Reopen Selected Task") { actions?.toggle?() }
                .disabled(actions?.toggle == nil)
            if let undo = actions?.undo {
                Divider()
                Button("Undo Last Action", action: undo)
                    .keyboardShortcut("z", modifiers: .command)
            }
            if let quickPlan = actions?.quickPlan {
                Button("Quick Plan...", action: quickPlan)
                    .keyboardShortcut("k", modifiers: .command)
            }
        }
    }
}

struct RepositoryMenuBar: View {
    @ObservedObject private var session = AppRepositoryWorkspaceSession.shared
    var body: some View {
        Group {
            if let model = session.model {
                InboxMenu(model: model)
            } else {
                Text(session.failure ?? "Open Next to sign in.")
            }
        }
        .padding().frame(width: 300)
        .task { await session.start(); await session.synchronize() }
    }
}

private struct InboxMenu: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    @State private var title = ""
    var body: some View {
        VStack(alignment: .leading) {
            TextField("New Inbox task", text: $title)
            Button("Add to Inbox") {
                let draft = title
                Task {
                    if await model.add(title: draft, description: "", projectID: nil), title == draft { title = "" }
                }
            }
            .disabled(model.isBusy || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let error = model.errorMessage { Text(error).font(.caption) }
            ForEach(model.tasks.filter { $0.content.projectId == nil }.prefix(8), id: \.id) { task in
                Button {
                    Task { _ = await model.toggle(task.id) }
                } label: {
                    Label(task.content.title, systemImage: task.content.status == .completed ? "checkmark.circle.fill" : "circle")
                }
                .disabled(model.isBusy || model.blockReason(task) != nil)
            }
        }
    }
}
#endif
