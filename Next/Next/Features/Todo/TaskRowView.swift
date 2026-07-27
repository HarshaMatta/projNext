import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct TaskRowView: View, Equatable {
    private enum Layout {
        static let rowSpacing: CGFloat = 8
        static let horizontalPadding: CGFloat = 9
        static let verticalPadding: CGFloat = 2
        static let rowHeight: CGFloat = 36
        static let checkboxSize: CGFloat = 18
        static let checkboxHitArea: CGFloat = 26
        static let warningHorizontalPadding: CGFloat = 4
        static let warningVerticalPadding: CGFloat = 1
    }

    let task: TaskItem
    let projectPalette: ProjectPalette
    let availableProjectTitles: [String]
    let toggleCompletion: () -> Void
    let updateDescription: (String) -> Void
    let updateScheduledDate: (String?) -> Void
    let moveTask: (String) -> Void
    let deleteTask: () -> Void
    var indentationLevel: Int = 0
    var subtaskProgress: (completed: Int, total: Int)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isEditing: Bool
    @State private var draftDescription: String = ""
    @State private var isDetailEditorPresented = false

    static func == (lhs: TaskRowView, rhs: TaskRowView) -> Bool {
        lhs.task == rhs.task && lhs.projectPalette == rhs.projectPalette
            && lhs.indentationLevel == rhs.indentationLevel
            && lhs.subtaskProgress?.completed == rhs.subtaskProgress?.completed
            && lhs.subtaskProgress?.total == rhs.subtaskProgress?.total
    }

    private var isCompleted: Bool {
        task.isCompletedCheckbox || task.effectiveStatus == .completed
    }

    private var rowFillColor: Color {
        if colorScheme == .dark {
            return isCompleted ? projectColor.opacity(0.14) : Color(red: 34/255, green: 34/255, blue: 32/255)
        } else {
            return isCompleted ? projectColor.opacity(0.12) : Color.surface
        }
    }

    private var checkmarkInk: Color {
        colorScheme == .dark ? Color.warmAlabaster : Color.inkPrimary
    }

    var projectColor: Color {
        if projectPalette == .none {
            return Color.inkSecondary
        } else {
            return PaperTheme.color(for: projectPalette, isLight: colorScheme != .dark)
        }
    }

    private var primaryInk: Color { colorScheme == .dark ? Color(red: 250/255, green: 248/255, blue: 245/255) : Color.inkPrimary }
    private var secondaryInk: Color { colorScheme == .dark ? Color.white.opacity(0.6) : Color.inkSecondary }

    var formattedDurationString: String? {
        guard let block = task.scheduledTimeBlock else { return nil }
        
        let timeRegex = try! NSRegularExpression(pattern: #"\[time:\s*([^\]]*)\]"#, options: [.caseInsensitive])
        let range = NSRange(task.rawLine.startIndex..<task.rawLine.endIndex, in: task.rawLine)
        if let match = timeRegex.firstMatch(in: task.rawLine, range: range) {
            if let tokenRange = Range(match.range(at: 1), in: task.rawLine) {
                let token = String(task.rawLine[tokenRange]).normalizedWhitespace()
                if !token.contains("-") {
                    return String(format: "%02d:%02d", block.startHour, block.startMinute)
                }
            }
        }
        
        let startStr = String(format: "%02d:%02d", block.startHour, block.startMinute)
        let minutes = block.durationInMinutes
        if minutes < 60 {
            return "\(startStr) (\(minutes)m)"
        } else {
            let hoursDecimal = Double(minutes) / 60.0
            let formattedHours: String
            if hoursDecimal.truncatingRemainder(dividingBy: 1) == 0 {
                formattedHours = String(format: "%.0f", hoursDecimal)
            } else {
                let str = String(format: "%.2f", hoursDecimal)
                if str.hasSuffix(".00") {
                    formattedHours = String(str.dropLast(3))
                } else if str.hasSuffix("0") {
                    formattedHours = String(str.dropLast())
                } else {
                    formattedHours = str
                }
            }
            return "\(startStr) (\(formattedHours)h)"
        }
    }

    var body: some View {
        TactileTaskRow(
            task: task,
            projectColor: projectColor,
            checkmarkInk: checkmarkInk,
            title: {
                Group {
                    if isEditing {
                        TextField("", text: $draftDescription)
                            .font(.editorialSans(16, weight: .medium))
                            .foregroundStyle(primaryInk)
                            .textFieldStyle(.plain)
                            .focused($isEditing)
                            .submitLabel(.done)
                            .onSubmit(commitInlineEdit)
                    } else {
                        Text(draftDescription)
                            .font(.editorialSans(16, weight: .medium))
                            .foregroundStyle(primaryInk)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .contentShape(Rectangle())
                            .onTapGesture(perform: beginEditing)
                    }
                }
                .opacity(isCompleted ? 0.48 : 1)
                .animation(PaperMotion.animation(.spring(response: 0.3, dampingFraction: 0.7), reduceMotion: reduceMotion), value: isCompleted)
            },
            trailing: {
                if task.showsFormatWarning {
                    HStack(spacing: 4) {
                        ForEach(task.warnings) { warning in
                            Text(warning.label)
                                .font(.organicMono(9, weight: .bold))
                                .foregroundStyle(primaryInk)
                                .padding(.horizontal, Layout.warningHorizontalPadding)
                                .padding(.vertical, Layout.warningVerticalPadding)
                                .background(Color.surfaceAccentSelected)
                                .clipShape(Capsule(style: .continuous))
                        }
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    if let subtaskProgress {
                        Text("\(subtaskProgress.completed)/\(subtaskProgress.total)")
                            .font(.organicMono(9, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                    }
                    Text(task.dateString)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(backgroundColorForDateState)
                        .foregroundColor(textColorForDateState)
                        .clipShape(Capsule())
                        .saturation(datePillSaturation)
                        .layoutPriority(1)
                        .fixedSize(horizontal: true, vertical: false)

                    if let recurrence = task.recurrence {
                        Text("🔁 \(recurrence.rawValue)")
                            .font(.organicMono(9, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.surfaceAccentSelected, in: Capsule())
                    }

                    if let rolledCount = task.rolledCount, rolledCount > 0 {
                        Text("↩️ rolled \(rolledCount)x")
                            .font(.organicMono(9, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.surfaceMuted, in: Capsule())
                    }

                    ForEach(task.tags, id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.organicMono(9, weight: .bold))
                            .foregroundStyle(secondaryInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.surfaceMuted, in: Capsule())
                    }

                    ForEach(task.links, id: \.absoluteString) { link in
                        Text("🔗 \(link.lastPathComponent.isEmpty ? link.host ?? "link" : link.lastPathComponent)")
                            .font(.organicMono(9, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.surfaceAccentSelected, in: Capsule())
                            .lineLimit(1)
                    }

                    if let durationStr = formattedDurationString {
                        Text(durationStr)
                            .font(.organicMono(10, weight: .medium))
                            .foregroundStyle(secondaryInk)
                    }
                }
            },
            updateModelCompletion: toggleCompletion
        )
        .padding(.leading, Layout.horizontalPadding + CGFloat(indentationLevel) * 18)
        .padding(.trailing, Layout.horizontalPadding)
        .padding(.vertical, Layout.verticalPadding)
        .frame(maxWidth: .infinity, minHeight: Layout.rowHeight, maxHeight: Layout.rowHeight)
        .background(isCompleted ? rowFillColor : Color.clear)
        .modifier(TaskSwipeModifier(markComplete: toggleCompletion))
        .animation(PaperMotion.animation(.spring(response: 0.3, dampingFraction: 0.7), reduceMotion: reduceMotion), value: isCompleted)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.5) {
            handleLongPress()
        }
        .onAppear {
            if draftDescription.isEmpty {
                draftDescription = task.displayDescription
            }
        }
        .onChange(of: task.displayDescription) { _, newValue in
            guard !isEditing else { return }
            draftDescription = newValue
        }
        .onChange(of: isEditing) { _, editing in
            if !editing {
                commitInlineEdit()
            }
        }
        .sheet(isPresented: $isDetailEditorPresented) {
            TaskPropertyEditorSheet(
                task: task,
                availableProjectTitles: availableProjectTitles,
                onSave: { newDescription, newProject, newScheduledDate in
                    let cleanDescription = newDescription.normalizedWhitespace()
                    if !cleanDescription.isEmpty && cleanDescription != task.displayDescription {
                        updateDescription(cleanDescription)
                    }
                    if newScheduledDate != task.scheduledDate {
                        updateScheduledDate(newScheduledDate)
                    }
                    if newProject != task.projectTitle {
                        moveTask(newProject)
                    }
                },
                onDelete: {
                    deleteTask()
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Color.canvas)
        }
    }

    private var daysUntilScheduled: Int? {
        guard let scheduledDate = task.scheduledDate,
              let date = Self.date(from: scheduledDate) else {
            return nil
        }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let scheduledDay = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: today, to: scheduledDay).day
    }

    private var datePillSaturation: Double {
        guard let days = daysUntilScheduled else {
            return 1.0
        }
        if days <= 0 {
            return 1.5 // extra saturation
        } else if days == 1 {
            return 1.25 // little extra saturation
        } else if days <= 7 {
            return 1.0 // base saturation
        } else {
            return 0.6 // less saturation
        }
    }

    private var backgroundColorForDateState: Color {
        if task.scheduledDate == nil {
            return colorScheme == .dark ? Color.white.opacity(0.08) : Color(red: 0.94, green: 0.94, blue: 0.92)
        } else {
            return projectColor.opacity(colorScheme == .dark ? 0.18 : 0.15)
        }
    }

    private var textColorForDateState: Color {
        if task.scheduledDate == nil {
            return colorScheme == .dark ? Color.white.opacity(0.7) : Color(red: 0.55, green: 0.55, blue: 0.55)
        } else {
            return projectColor
        }
    }

    private static func date(from string: String?) -> Date? {
        guard let string else { return nil }
        return TaskRowFormatters.isoDate.date(from: string)
    }

    private static func displayDateString(for date: Date) -> String {
        TaskRowFormatters.displayDate.string(from: date)
    }

    private func handleCheckboxToggle() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif

        PaperMotion.perform(.spring(response: 0.3, dampingFraction: 0.7), reduceMotion: reduceMotion) {
            toggleCompletion()
        }
    }

    private func beginEditing() {
        NotificationCenter.default.post(name: .nextHandoffTaskViewed, object: task)
        draftDescription = task.displayDescription
        isEditing = true
    }

    private func handleLongPress() {
        #if os(iOS)
        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.prepare()
        generator.impactOccurred()
        #endif
        isDetailEditorPresented = true
    }

    private func commitInlineEdit() {
        let normalizedDraft = draftDescription.normalizedWhitespace()
        if normalizedDraft.isEmpty {
            draftDescription = task.displayDescription
        } else if normalizedDraft != task.displayDescription {
            draftDescription = normalizedDraft
            updateDescription(normalizedDraft)
        }

        if isEditing {
            isEditing = false
        }
    }
}

private struct TaskPropertyEditorSheet: View {
    let task: TaskItem
    let availableProjectTitles: [String]
    let onSave: (String, String, String?) -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draftDescription: String
    @State private var selectedProjectTitle: String
    @State private var includesScheduledDate: Bool
    @State private var draftScheduledDate: Date
    @State private var showingNewProjectAlert = false
    @State private var newProjectName = ""

    private let deleteTint = Color.destructive

    init(
        task: TaskItem,
        availableProjectTitles: [String],
        onSave: @escaping (String, String, String?) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.task = task
        self.availableProjectTitles = availableProjectTitles
        self.onSave = onSave
        self.onDelete = onDelete
        _draftDescription = State(initialValue: task.displayDescription)
        _selectedProjectTitle = State(initialValue: task.projectTitle)
        let initialScheduledDate = Self.date(from: task.scheduledDate) ?? Calendar.current.startOfDay(for: .now)
        _includesScheduledDate = State(initialValue: task.scheduledDate != nil)
        _draftScheduledDate = State(initialValue: initialScheduledDate)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Edit Task")
                    .font(.literarySerif(24, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                editorField(title: "Task Name") {
                    TextField("Task name", text: $draftDescription, axis: .vertical)
                        .font(.editorialSans(16, weight: .medium))
                        .foregroundStyle(Color.inkPrimary)
                        .textFieldStyle(.plain)
                        .lineLimit(1...4)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .paperSurface(fill: Color.surfaceEditor, stroke: PaperTheme.softLine, shadow: false)
                }

                editorField(title: "Section") {
                    Menu {
                        Button("General") {
                            selectedProjectTitle = "General"
                        }
                        ForEach(availableProjectTitles.filter { $0 != "General" }, id: \.self) { title in
                            Button(title) {
                                selectedProjectTitle = title
                            }
                        }
                        Button("New Project…") {
                            showingNewProjectAlert = true
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(selectedProjectTitle)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .font(.organicMono(11, weight: .medium))
                        .foregroundStyle(Color.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .paperSurface(fill: Color.surfaceEditor, stroke: PaperTheme.softLine, shadow: false)
                    }
                    .buttonStyle(.plain)
                }

                editorField(title: "Date") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Button {
                                PaperMotion.perform(.spring(response: 0.24, dampingFraction: 0.86), reduceMotion: reduceMotion) {
                                    if includesScheduledDate {
                                        includesScheduledDate = false
                                    } else {
                                        draftScheduledDate = Self.date(from: task.scheduledDate) ?? Calendar.current.startOfDay(for: .now)
                                        includesScheduledDate = true
                                    }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: includesScheduledDate ? "calendar.badge.checkmark" : "calendar.badge.plus")
                                        .font(.system(size: 12, weight: .semibold))

                                    Text(includesScheduledDate ? Self.displayDateString(for: draftScheduledDate) : "Add date")
                                        .lineLimit(1)
                                }
                                .font(.organicMono(11, weight: .medium))
                                .foregroundStyle(Color.inkPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .paperSurface(
                                    fill: includesScheduledDate ? Color.surfaceAccentSelected : Color.surfaceEditor,
                                    stroke: PaperTheme.softLine,
                                    shadow: false
                                )
                            }
                            .buttonStyle(.plain)

                            if includesScheduledDate {
                                Button("Clear") {
                                    PaperMotion.perform(.spring(response: 0.24, dampingFraction: 0.86), reduceMotion: reduceMotion) {
                                        includesScheduledDate = false
                                    }
                                }
                                .font(.organicMono(11, weight: .medium))
                                .foregroundStyle(Color.inkSecondary)
                                .buttonStyle(.plain)
                            }
                        }

                        if includesScheduledDate {
                            DatePicker(
                                "Scheduled Date",
                                selection: $draftScheduledDate,
                                displayedComponents: .date
                            )
                            .datePickerStyle(.graphical)
                            .labelsHidden()
                            .padding(12)
                            .paperSurface(fill: Color.surfaceEditor, stroke: PaperTheme.softLine, shadow: false)
                        }
                    }
                }

                if task.rawLine.contains("[") {
                    editorField(title: "Metadata") {
                        Text(task.rawLine)
                            .font(.organicMono(11, weight: .medium))
                            .foregroundStyle(Color.inkSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color.surfaceEditor)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(PaperTheme.softLine, lineWidth: 0.5)
                            )
                    }
                }

                HStack(spacing: 10) {
                    Button(action: {
                        onSave(
                            draftDescription,
                            selectedProjectTitle,
                            includesScheduledDate ? Self.isoDateString(for: draftScheduledDate) : nil
                        )
                        dismiss()
                    }) {
                        Text("Save Changes")
                            .font(.editorialSans(15, weight: .semibold))
                            .foregroundStyle(Color.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.surfaceSuccess)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button(action: {
                        onDelete()
                        dismiss()
                    }) {
                        Text("Delete Task")
                            .font(.editorialSans(15, weight: .semibold))
                            .foregroundStyle(deleteTint)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.surfaceEditor)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.destructiveStroke, lineWidth: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(PaperTheme.emphasisLine, lineWidth: 0.5)
                    )
                    .shadow(color: PaperTheme.shadow, radius: 2, x: 0, y: 1)
            )
            .padding(16)
        }
        .background(Color.canvas)
        .alert("New Project", isPresented: $showingNewProjectAlert) {
            TextField("Project Name", text: $newProjectName)
            Button("Cancel", role: .cancel) {
                newProjectName = ""
            }
            Button("Create") {
                let name = newProjectName.normalizedWhitespace()
                if !name.isEmpty {
                    selectedProjectTitle = name
                }
                newProjectName = ""
            }
        } message: {
            Text("Enter a new project name.")
        }
    }

    @ViewBuilder
    private func editorField<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.organicMono(11, weight: .medium))
                .foregroundStyle(Color.inkSecondary)
            content()
        }
    }

    private static func date(from string: String?) -> Date? {
        guard let string else { return nil }
        return TaskRowFormatters.isoDate.date(from: string)
    }

    private static func isoDateString(for date: Date) -> String {
        TaskRowFormatters.isoDate.string(from: date)
    }

    private static func displayDateString(for date: Date) -> String {
        TaskRowFormatters.displayDate.string(from: date)
    }
}

private struct TaskSwipeModifier: ViewModifier {
    let markComplete: () -> Void

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button("Complete", action: markComplete)
                    .tint(Color.selectionAccent)
            }
        #else
        content
        #endif
    }
}

extension TaskItem {
    var dateString: String {
        guard let scheduledDate = self.scheduledDate else { return "No Date" }
        if let date = TaskRowFormatters.isoDate.date(from: scheduledDate) {
            return TaskRowFormatters.displayDate.string(from: date)
        }
        return scheduledDate
    }
}

/// Cached DateFormatter singletons for TaskRowView and TaskPropertyEditorSheet.
/// DateFormatter allocation costs ~170µs per call and TaskItem.dateString is a
/// computed property called on every render pass of every task row.
private enum TaskRowFormatters {
    /// Parses/formats ISO-8601 date strings stored in the vault (e.g. "2026-07-26").
    static let isoDate: DateFormatter = {
        let f = DateFormatter()
        f.calendar = .current
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Formats dates for display in the row date pill (e.g. "Sun, Jul 26").
    static let displayDate: DateFormatter = {
        let f = DateFormatter()
        f.calendar = .current
        f.dateFormat = "EEE, MMM d"
        return f
    }()
}
