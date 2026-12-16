import Combine
import SwiftUI

/// Coordinates reversible workspace actions through Foundation's `UndoManager`
/// and presents an auto-dismissing bottom toast for quick one-tap undo.
@MainActor
final class WorkspaceUndoController: ObservableObject {
    struct Entry {
        let label: String
        let undo: @MainActor () async -> Bool
    }

    let undoManager = UndoManager()
    @Published private(set) var toastMessage: String?
    @Published private(set) var canUndo = false
    @Published private(set) var isUndoing = false

    private var entries: [Entry] = []
    private var dismissTask: Task<Void, Never>?

    func register(label: String, undo: @escaping @MainActor () async -> Bool) {
        entries.append(Entry(label: label, undo: undo))
        if entries.count > 30 {
            entries.removeFirst(entries.count - 30)
        }
        canUndo = !entries.isEmpty
        undoManager.registerUndo(withTarget: self) { target in
            Task { @MainActor in
                await target.performUndo()
            }
        }
        undoManager.setActionName(label)
        showToast(label)
    }

    func performUndo() async {
        guard !isUndoing, let entry = entries.popLast() else { return }
        canUndo = !entries.isEmpty
        isUndoing = true
        defer { isUndoing = false }
        let succeeded = await entry.undo()
        if succeeded {
            hideToast()
        } else {
            showToast("Unable to undo right now")
        }
    }

    func showToast(_ message: String) {
        dismissTask?.cancel()
        toastMessage = message
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    func hideToast() {
        dismissTask?.cancel()
        dismissTask = nil
        toastMessage = nil
    }
}

/// Unobtrusive bottom toast surfaced after reversible workspace edits.
struct WorkspaceUndoToast: View {
    @ObservedObject var controller: WorkspaceUndoController

    var body: some View {
        if let message = controller.toastMessage {
            HStack(spacing: 12) {
                Text(message)
                    .font(.editorialSans(13, weight: .medium))
                    .foregroundStyle(Color.canvas)
                    .lineLimit(1)

                if controller.canUndo {
                    Button {
                        Task { await controller.performUndo() }
                    } label: {
                        Text(controller.isUndoing ? "Undoing…" : "Undo")
                            .font(.editorialSans(13, weight: .bold))
                            .foregroundStyle(Color.selectionAccent)
                    }
                    .buttonStyle(.plain)
                    .disabled(controller.isUndoing)
                    .accessibilityIdentifier("workspace-undo-button")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.inkPrimary, in: Capsule(style: .continuous))
            .shadow(color: PaperTheme.shadow, radius: 6, x: 0, y: 2)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workspace-undo-toast")
        }
    }
}
