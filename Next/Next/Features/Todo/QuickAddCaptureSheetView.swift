import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Intrinsic-height content shared by the iOS capture overlay and the macOS sheet.
struct QuickAddCaptureSheetView: View {
    private enum WhenOption: Equatable, Identifiable {
        case today
        case tomorrow
        case nextWeek
        case noDate
        case custom(Date)

        var id: String {
            switch self {
            case .today: "today"
            case .tomorrow: "tomorrow"
            case .nextWeek: "nextWeek"
            case .noDate: "noDate"
            case let .custom(date): "custom-\(date.timeIntervalSinceReferenceDate)"
            }
        }

        var label: String {
            switch self {
            case .today: "Today"
            case .tomorrow: "Tomorrow"
            case .nextWeek: "Next Week"
            case .noDate: "No Date"
            case let .custom(date): Self.displayDateFormatter.string(from: date)
            }
        }

        var isCustom: Bool {
            if case .custom = self { return true }
            return false
        }

        private static let displayDateFormatter: DateFormatter = {
            let formatter = DateFormatter()
            formatter.calendar = .current
            formatter.locale = .current
            formatter.dateFormat = "EEE, MMM d"
            return formatter
        }()
    }

    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    @Environment(\.dismiss) private var systemDismiss
    @ObservedObject var workspaceStore: WorkspaceStore
    let onDismiss: (() -> Void)?
    @State private var draftTask = ""
    @State private var selectedProjectTitle = "General"
    @State private var selectedWhen: WhenOption = .noDate
    @State private var projectManagementMode: ProjectManagementMode?
    @State private var isCustomDatePickerPresented = false
    @State private var customDateDraft = Calendar.current.startOfDay(for: .now)
    @FocusState private var isTaskFieldFocused: Bool

    init(workspaceStore: WorkspaceStore, onDismiss: (() -> Void)? = nil) {
        self.workspaceStore = workspaceStore
        self.onDismiss = onDismiss
    }

    private var projectTitles: [String] {
        ["General"] + workspaceStore.projectTitles.filter {
            $0.caseInsensitiveCompare("General") != .orderedSame
        }
    }

    private var standardWhenOptions: [WhenOption] {
        [.today, .tomorrow, .nextWeek, .noDate]
    }

    private var panelFill: Color {
        Color.surfaceElevated
    }

    private var controlFill: Color {
        Color.surfaceEditor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            TextField("What needs to be done?", text: $draftTask, axis: .vertical)
                .focused($isTaskFieldFocused)
                .font(.body)
                .foregroundStyle(Color.inkPrimary)
                .textFieldStyle(.plain)
                .lineLimit(1...2)
                .padding(10)
                .background(controlFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .paperControlBorder(RoundedRectangle(cornerRadius: 10, style: .continuous), stroke: PaperTheme.softLine)

            HStack(spacing: 8) {
                projectPicker
                    .frame(maxWidth: 132, alignment: .leading)

                dateShortcuts
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .background(panelFill)
        #if os(macOS)
        .frame(minWidth: 420)
        #endif
        .sheet(item: $projectManagementMode) { mode in
            ProjectManagementSheet(
                mode: mode,
                workspaceStore: workspaceStore,
                onCreated: { createdName in
                    selectedProjectTitle = createdName
                }
            )
        }
        .sheet(isPresented: $isCustomDatePickerPresented) {
            customDatePicker
        }
        .onAppear {
            Task { @MainActor in
                isTaskFieldFocused = true
            }
        }
    }

    private var header: some View {
        HStack {
            Button("Cancel", action: dismiss)
                .foregroundStyle(Color.inkSecondary)

            Spacer()

            Text("Quick Capture")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.inkPrimary)

            Spacer()

            Button("Add", action: saveTask)
                .fontWeight(.semibold)
                .foregroundStyle(Color.selectionAccent)
                .disabled(draftTask.normalizedWhitespace().isEmpty)
        }
    }

    private var projectPicker: some View {
        Menu {
            ForEach(projectTitles, id: \.self) { title in
                Button(title) {
                    selectedProjectTitle = title
                }
            }

            Divider()

            Button {
                projectManagementMode = .create
            } label: {
                Label("Add Project…", systemImage: "plus")
            }
        } label: {
            Label(selectedProjectTitle, systemImage: "folder")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.inkPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(controlFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Project: \(selectedProjectTitle)")
    }

    private var dateShortcuts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(standardWhenOptions) { option in
                    whenButton(option)
                }

                Button(action: presentCustomDatePicker) {
                    Group {
                        if selectedWhen.isCustom {
                            Text(selectedWhen.label)
                        } else {
                            Image(systemName: "calendar")
                        }
                    }
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(selectedWhen.isCustom ? Color.selectionAccent.opacity(0.18) : controlFill, in: Capsule())
                    .foregroundStyle(selectedWhen.isCustom ? Color.selectionAccent : Color.inkPrimary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(selectedWhen.isCustom ? "Custom date: \(selectedWhen.label)" : "Choose custom date")
                .accessibilityAddTraits(selectedWhen.isCustom ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("When")
    }

    private var customDatePicker: some View {
        NavigationStack {
            DatePicker(
                "Date",
                selection: $customDateDraft,
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .padding()
            .navigationTitle("Custom Date")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        isCustomDatePickerPresented = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        selectedWhen = .custom(Calendar.current.startOfDay(for: customDateDraft))
                        isCustomDatePickerPresented = false
                    }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium])
        #endif
    }

    private func whenButton(_ option: WhenOption) -> some View {
        Button(option.label) {
            selectedWhen = option
        }
        .font(.caption.weight(.medium))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(selectedWhen == option ? Color.selectionAccent.opacity(0.18) : controlFill, in: Capsule())
        .foregroundStyle(selectedWhen == option ? Color.selectionAccent : Color.inkPrimary)
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedWhen == option ? .isSelected : [])
    }

    private func presentCustomDatePicker() {
        if case let .custom(date) = selectedWhen {
            customDateDraft = date
        } else {
            customDateDraft = Calendar.current.startOfDay(for: .now)
        }
        isCustomDatePickerPresented = true
    }

    private func scheduledDate() -> Date? {
        let calendar = Calendar.current

        switch selectedWhen {
        case .today:
            return calendar.startOfDay(for: .now)
        case .tomorrow:
            return calendar.date(byAdding: .day, value: 1, to: .now).map(calendar.startOfDay(for:))
        case .nextWeek:
            return calendar.nextDate(
                after: .now,
                matching: DateComponents(weekday: 2),
                matchingPolicy: .nextTimePreservingSmallerComponents
            ).map(calendar.startOfDay(for:))
        case .noDate:
            return nil
        case let .custom(date):
            return calendar.startOfDay(for: date)
        }
    }

    private func saveTask() {
        let description = draftTask.normalizedWhitespace()
        guard !description.isEmpty else { return }

        workspaceStore.createTask(
            description: description,
            projectTitle: selectedProjectTitle,
            scheduledDate: scheduledDate().map(Self.isoDateFormatter.string(from:))
        )

        #if os(iOS)
        HapticFeedbackEngine.shared.proposalSuccess()
        #endif
        dismiss()
    }

    private func dismiss() {
        isTaskFieldFocused = false
        if let onDismiss {
            onDismiss()
        } else {
            systemDismiss()
        }
    }
}
