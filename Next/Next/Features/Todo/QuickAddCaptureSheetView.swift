import SwiftUI

struct QuickAddCaptureSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var workspaceStore: WorkspaceStore
    @State private var draftTask = ""
    @State private var selectedProjectTitle = "General"
    @State private var includesScheduledDate = false
    @State private var draftScheduledDate = Calendar.current.startOfDay(for: .now)

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("What needs to be done?", text: $draftTask, axis: .vertical)
                    .font(.body)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(3...6)
                    .padding(.horizontal)

                Form {
                    Picker("Project", selection: $selectedProjectTitle) {
                        ForEach(workspaceStore.projectTitles, id: \.self) { title in
                            Text(title).tag(title)
                        }
                    }

                    Toggle("Schedule Date", isOn: $includesScheduledDate)

                    if includesScheduledDate {
                        DatePicker(
                            "Date",
                            selection: $draftScheduledDate,
                            displayedComponents: [.date]
                        )
                    }
                }
                .formStyle(.grouped)
            }
            .navigationTitle("Quick Add Task")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        saveTask()
                    }
                    .disabled(draftTask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 320)
        #endif
    }

    private func saveTask() {
        let trimmed = draftTask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let dateString: String?
        if includesScheduledDate {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            dateString = formatter.string(from: draftScheduledDate)
        } else {
            dateString = nil
        }

        workspaceStore.createTask(
            description: trimmed,
            projectTitle: selectedProjectTitle,
            scheduledDate: dateString
        )

        dismiss()
    }
}
