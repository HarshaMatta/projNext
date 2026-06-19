import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct TodoView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var workspaceStore: WorkspaceStore
    let startChat: (String) -> Void
    @State private var expandedGroupIDs: Set<String> = []
    @State private var isComposerExpanded = false
    @State private var draftTask = ""

    @State private var selectedProjectTitle = "General"
    @State private var newProjectTitle = ""
    @State private var includesScheduledDate = false
    @State private var draftScheduledDate = Calendar.current.startOfDay(for: .now)
    @State private var colorEditingGroup: ProjectTaskGroup?

    var body: some View {
        WorkspaceScreenShell(
            spacing: 18,
            horizontalPadding: 20,
            topPadding: 28,
            bottomPadding: 20
        ) {
            WorkspaceHeader(
                title: "To-do View"
            ) {
                AppearanceSettingsButton()
            }

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 8) {

                    QuickAddTaskCard(
                        isExpanded: $isComposerExpanded,
                        draftTask: $draftTask,
                        selectedProjectTitle: $selectedProjectTitle,
                        newProjectTitle: $newProjectTitle,
                        includesScheduledDate: $includesScheduledDate,
                        draftScheduledDate: $draftScheduledDate,
                        availableProjectTitles: workspaceStore.projectTitles,
                        addTask: createTask
                    )

                    ForEach(workspaceStore.projectTaskGroups, id: \.id) { group in
                        DisclosureGroup(
                            isExpanded: binding(for: group.id),
                            content: {
                                VStack(spacing: 2) {
                                    ForEach(group.tasks, id: \.id) { task in
                                        TaskRowView(
                                            task: task,
                                            projectPalette: ProjectAccentCatalog.shared.palette(for: task.projectTitle),
                                            availableProjectTitles: workspaceStore.projectTitles,
                                            toggleCompletion: {
                                                #if canImport(UIKit)
                                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                                                #endif
                                                workspaceStore.toggleTaskCompletion(task)
                                            },
                                            updateDescription: { newText in
                                                workspaceStore.updateTaskDescription(task, newDescription: newText)
                                            },
                                            updateScheduledDate: { newDate in
                                                workspaceStore.updateTaskScheduledDate(task, newScheduledDate: newDate)
                                            },
                                            moveTask: { newProject in
                                                workspaceStore.moveTask(task, toProject: newProject)
                                            },
                                            deleteTask: {
                                                workspaceStore.deleteTask(taskID: task.id)
                                            }
                                        )
                                        .equatable()
                                    }
                                }
                                .padding(.top, 4)
                            },
                            label: {
                                HStack {
                                    let palette = ProjectAccentCatalog.shared.palette(for: group.title)
                                    let isLight = colorScheme != .dark
                                    let titleColor = palette == .none ? Color.inkPrimary : PaperTheme.color(for: palette, isLight: isLight)
                                    let badgeColor = palette == .none ? Color.inkMuted : PaperTheme.color(for: palette, isLight: isLight)

                                    Text(group.title)
                                        .font(.literarySerif(20, weight: .semibold))
                                        .foregroundStyle(titleColor)

                                    Spacer()

                                    Text("\(group.tasks.count)")
                                        .font(.organicMono(11, weight: .medium))
                                        .foregroundStyle(badgeColor)
                                }
                                .contentShape(Rectangle())
                                .onLongPressGesture(minimumDuration: 0.5) {
                                    #if canImport(UIKit)
                                    let generator = UIImpactFeedbackGenerator(style: .medium)
                                    generator.prepare()
                                    generator.impactOccurred()
                                    #endif
                                    colorEditingGroup = group
                                }
                            }
                        )
                        .padding(8)
                        .paperCardStyle()
                    }

                    if workspaceStore.projectTaskGroups.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: "tray")
                                .font(.system(size: 36, weight: .light))
                                .foregroundStyle(Color.inkMuted)

                            Text("Your workspace is empty")
                                .font(.literarySerif(18, weight: .semibold))
                                .foregroundStyle(Color.inkPrimary)

                            Text("Add your first task using the composer above, or link a vault folder that already contains Markdown task files.")
                                .font(.editorialSans(14))
                                .foregroundStyle(Color.inkSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(24)
                        .paperCardStyle()
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            if expandedGroupIDs.isEmpty {
                expandedGroupIDs = Set(workspaceStore.projectTaskGroups.map(\.id))
            }
        }
        .onChange(of: workspaceStore.projectTaskGroups.map(\.id)) { _, newIDs in
            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                expandedGroupIDs.formUnion(newIDs)
            }
        }
        .onChange(of: workspaceStore.projectTitles) { _, newTitles in
            if
                selectedProjectTitle != QuickAddTaskCard.newProjectOption,
                selectedProjectTitle != "General",
                !newTitles.contains(selectedProjectTitle)
            {
                selectedProjectTitle = "General"
            }
        }
        .sheet(item: $colorEditingGroup) { group in
            ProjectColorEditorSheet(group: group, workspaceStore: workspaceStore)
                .presentationDetents([.height(240)])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.canvas)
        }
    }

    private func binding(for groupID: String) -> Binding<Bool> {
        Binding {
            expandedGroupIDs.contains(groupID)
        } set: { isExpanded in
            if isExpanded {
                expandedGroupIDs.insert(groupID)
            } else {
                expandedGroupIDs.remove(groupID)
            }
        }
    }

    private func isoDateString(forOffset offset: Int) -> String {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.dateFormat = "yyyy-MM-dd"
        let date = Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
        return formatter.string(from: date)
    }

    private func createTask() {
        let normalizedDescription = draftTask.normalizedWhitespace()
        let normalizedProjectTitle = newProjectTitle.normalizedWhitespace()
        let resolvedProjectTitle = selectedProjectTitle == QuickAddTaskCard.newProjectOption
            ? normalizedProjectTitle
            : selectedProjectTitle

        guard !normalizedDescription.isEmpty else { return }
        guard selectedProjectTitle != QuickAddTaskCard.newProjectOption || !normalizedProjectTitle.isEmpty else { return }

        workspaceStore.createTask(
            description: normalizedDescription,
            projectTitle: resolvedProjectTitle,
            scheduledDate: includesScheduledDate ? isoDateString(for: draftScheduledDate) : nil
        )

        draftTask = ""
        newProjectTitle = ""
        includesScheduledDate = false
        draftScheduledDate = Calendar.current.startOfDay(for: .now)
        selectedProjectTitle = "General"

        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            isComposerExpanded = false
        }
    }

    private func isoDateString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

private struct QuickAddTaskCard: View {
    static let newProjectOption = "__new_project__"

    @Environment(\.colorScheme) private var colorScheme
    @Binding var isExpanded: Bool
    @Binding var draftTask: String
    @Binding var selectedProjectTitle: String
    @Binding var newProjectTitle: String
    @Binding var includesScheduledDate: Bool
    @Binding var draftScheduledDate: Date
    let availableProjectTitles: [String]
    let addTask: () -> Void

    private var composerStrokeColor: Color {
        let projectTitleToLookup: String
        if selectedProjectTitle == Self.newProjectOption {
            projectTitleToLookup = newProjectTitle
        } else {
            projectTitleToLookup = selectedProjectTitle
        }
        
        let palette = ProjectAccentCatalog.shared.palette(for: projectTitleToLookup)
        if palette == .none {
            return PaperTheme.emphasisLine
        } else {
            return PaperTheme.color(for: palette, isLight: colorScheme != .dark)
        }
    }

    private var projectOptions: [String] {
        ["General"] + availableProjectTitles + [Self.newProjectOption]
    }

    private var isAddDisabled: Bool {
        draftTask.normalizedWhitespace().isEmpty ||
        (selectedProjectTitle == Self.newProjectOption && newProjectTitle.normalizedWhitespace().isEmpty)
    }

    private var selectedProjectLabel: String {
        switch selectedProjectTitle {
        case Self.newProjectOption:
            return newProjectTitle.normalizedWhitespace().isEmpty ? "New Project" : newProjectTitle.normalizedWhitespace()
        default:
            return selectedProjectTitle
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                TextField("Add a task...", text: $draftTask, axis: .vertical)
                    .font(.editorialSans(16, weight: .medium))
                    .foregroundStyle(Color.inkPrimary)
                    .textFieldStyle(.plain)
                    .lineLimit(1...3)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .paperSurface(fill: Color.surfaceMuted, stroke: composerStrokeColor, shadow: false)
                    .onTapGesture {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                            isExpanded = true
                        }
                    }
                    .onSubmit(addTask)

                Button {
                    if isExpanded {
                        addTask()
                    } else {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                            isExpanded = true
                        }
                    }
                } label: {
                    Image(systemName: isExpanded ? "plus" : "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isExpanded && isAddDisabled ? Color.disabledForeground : Color.inkPrimary)
                        .frame(width: 44, height: 44)
                        .background(isExpanded && !isAddDisabled ? Color.surfaceSuccess : Color.surfaceMuted)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(PaperTheme.emphasisLine, lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
                .disabled(isExpanded && isAddDisabled)
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Button {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                includesScheduledDate.toggle()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: includesScheduledDate ? "calendar.badge.checkmark" : "calendar")
                                    .font(.system(size: 12, weight: .semibold))

                                Text(includesScheduledDate ? shortDateLabel(for: draftScheduledDate) : "Add date")
                                    .lineLimit(1)
                            }
                            .font(.organicMono(11, weight: .medium))
                            .foregroundStyle(Color.inkPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .paperSurface(
                                fill: includesScheduledDate ? Color.surfaceAccentSelected : Color.surfaceMuted,
                                stroke: PaperTheme.emphasisLine,
                                shadow: false
                            )
                        }
                        .buttonStyle(.plain)

                        Menu {
                            ForEach(projectOptions, id: \.self) { projectTitle in
                                Button(projectTitle == Self.newProjectOption ? "New Project…" : projectTitle) {
                                    selectedProjectTitle = projectTitle
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(selectedProjectLabel)
                                    .lineLimit(1)

                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .font(.organicMono(11, weight: .medium))
                            .foregroundStyle(Color.inkPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.emphasisLine, shadow: false)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                isExpanded = false
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color.inkMuted)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                    }

                    if includesScheduledDate {
                        DatePicker(
                            "Date",
                            selection: $draftScheduledDate,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.compact)
                        .labelsHidden()
                    }

                    if selectedProjectTitle == Self.newProjectOption {
                        TextField("New project name", text: $newProjectTitle)
                            .font(.editorialSans(15, weight: .medium))
                            .foregroundStyle(Color.inkPrimary)
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .paperSurface(fill: Color.surfaceMuted, stroke: composerStrokeColor, shadow: false)
                    }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(16)
        .paperCardStyle()
    }

    private func shortDateLabel(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.dateFormat = "EEE, MMM d"
        return formatter.string(from: date)
    }
}

private struct ProjectColorEditorSheet: View {
    let group: ProjectTaskGroup
    let workspaceStore: WorkspaceStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let palette = ProjectAccentCatalog.shared.palette(for: group.title)
        let isLight = colorScheme != .dark
        let currentColor = palette == .none ? Color.inkPrimary : PaperTheme.color(for: palette, isLight: isLight)
        
        VStack(alignment: .leading, spacing: 24) {
            // Header Color Indicator
            HStack(spacing: 12) {
                Circle()
                    .fill(currentColor)
                    .frame(width: 18, height: 18)
                
                Text(group.title)
                    .font(.literarySerif(24, weight: .semibold))
                    .foregroundStyle(Color(red: 44/255, green: 42/255, blue: 41/255))
                Spacer()
            }
            
            // Palette Picker
            VStack(alignment: .leading, spacing: 12) {
                Text("Project Color")
                    .font(.organicMono(11, weight: .medium))
                    .foregroundStyle(Color.inkSecondary)
                    .textCase(.uppercase)
                
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(ProjectPalette.allCases.filter { $0 != .none }, id: \.self) { p in
                            let pColor = PaperTheme.color(for: p, isLight: isLight)
                            let isSelected = palette == p
                            
                            Button {
                                workspaceStore.updateProjectColor(for: group.title, to: p)
                                #if canImport(UIKit)
                                let generator = UISelectionFeedbackGenerator()
                                generator.selectionChanged()
                                #endif
                                dismiss()
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(pColor)
                                        .frame(width: 44, height: 44)
                                    
                                    if isSelected {
                                        Circle()
                                            .stroke(Color.inkPrimary, lineWidth: 2)
                                            .frame(width: 52, height: 52)
                                    }
                                }
                                .padding(4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
            
            Spacer()
        }
        .padding(24)
        .background(Color.canvas.ignoresSafeArea())
    }
}
