import NextCore
import SwiftUI

enum ProjectManagementMode: Identifiable {
    case create
    case manage(String)

    var id: String {
        switch self {
        case .create: "create"
        case let .manage(title): "manage:\(title)"
        }
    }
}

struct ProjectManagementSheet: View {
    let mode: ProjectManagementMode
    @ObservedObject var workspaceStore: WorkspaceStore
    var onCreated: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var projectName = ""
    @State private var selectedPalette: ProjectPalette = .matcha
    @State private var reassignmentProject = "General"
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var confirmsDeletion = false
    @FocusState private var isNameFieldFocused: Bool

    private var isCreating: Bool {
        sourceProject == nil
    }

    private var sourceProject: String? {
        guard case let .manage(title) = mode else { return nil }
        return title
    }

    private var deletionDestinations: [String] {
        ["General"] + workspaceStore.projectTitles.filter { title in
            guard let sourceProject else { return true }
            return title.caseInsensitiveCompare(sourceProject) != .orderedSame &&
                title.caseInsensitiveCompare("General") != .orderedSame
        }
    }

    private var trimmedName: String {
        projectName.normalizedWhitespace()
    }

    private var canSubmit: Bool {
        !trimmedName.isEmpty && !isWorking
    }

    private var activeColor: Color {
        selectedPalette == .none
            ? Color.inkPrimary
            : PaperTheme.color(for: selectedPalette, isLight: colorScheme != .dark)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            headerSection

            VStack(alignment: .leading, spacing: 18) {
                projectNameSection
                paletteSection

                if !isCreating {
                    dangerZoneSection
                }

                if let errorMessage {
                    errorSection(errorMessage)
                }
            }

            footerSection
        }
        .padding(24)
        #if os(macOS)
        .frame(minWidth: 420, maxWidth: 460)
        #else
        .frame(maxWidth: .infinity)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
        .background(Color.canvas.ignoresSafeArea())
        .confirmationDialog(
            "Delete \(sourceProject ?? "project")?",
            isPresented: $confirmsDeletion,
            titleVisibility: .visible
        ) {
            Button("Delete and Move Tasks", role: .destructive) { deleteProject() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All tasks will move to \"\(reassignmentProject)\". This cannot be undone.")
        }
        .onAppear {
            if let sourceProject {
                projectName = sourceProject
                selectedPalette = ProjectAccentCatalog.shared.palette(for: sourceProject)
            } else {
                selectedPalette = .matcha
            }
            reassignmentProject = deletionDestinations.first ?? "General"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                isNameFieldFocused = true
            }
        }
    }

    // MARK: - Header
    @ViewBuilder
    private var headerSection: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(activeColor.opacity(0.16))
                    .frame(width: 40, height: 40)

                Image(systemName: isCreating ? "folder.badge.plus" : "slider.horizontal.3")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(activeColor)
            }
            .animation(PaperMotion.interactive, value: selectedPalette)

            VStack(alignment: .leading, spacing: 2) {
                Text(isCreating ? "New Project" : "Manage Project")
                    .font(.literarySerif(20, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                Text(isCreating ? "Create a dedicated tasks document in your vault." : "Update project settings or reassign and delete.")
                    .font(.editorialSans(12))
                    .foregroundStyle(Color.inkSecondary)
            }

            Spacer()
        }
    }

    // MARK: - Project Name Section
    @ViewBuilder
    private var projectNameSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Project Name")
                .font(.organicMono(10, weight: .medium))
                .foregroundStyle(Color.inkSecondary)
                .textCase(.uppercase)

            HStack(spacing: 10) {
                Image(systemName: "folder")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(activeColor)

                TextField(isCreating ? "e.g. Design System, Launch Sprint…" : "Project name", text: $projectName)
                    .font(.editorialSans(14))
                    .foregroundStyle(Color.inkPrimary)
                    .textFieldStyle(.plain)
                    .disabled(isWorking)
                    .focused($isNameFieldFocused)
                    .onSubmit {
                        if canSubmit { submitPrimaryAction() }
                    }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .paperSurface(
                fill: Color.surfaceMuted,
                stroke: isNameFieldFocused ? Color.selectionAccent : Color.line,
                shadow: false
            )

            if !trimmedName.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 9))
                    Text("01_Projects/\(trimmedName).tasks.md")
                        .font(.organicMono(10))
                }
                .foregroundStyle(Color.inkSubtle)
                .transition(.opacity)
            }
        }
    }

    // MARK: - Palette Section
    @ViewBuilder
    private var paletteSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Accent Color")
                .font(.organicMono(10, weight: .medium))
                .foregroundStyle(Color.inkSecondary)
                .textCase(.uppercase)

            HStack(spacing: 12) {
                ForEach(ProjectPalette.allCases.filter { $0 != .none }, id: \.self) { palette in
                    let paletteColor = PaperTheme.color(for: palette, isLight: colorScheme != .dark)
                    let isSelected = selectedPalette == palette

                    Button {
                        selectedPalette = palette
                    } label: {
                        ZStack {
                            Circle()
                                .fill(paletteColor)
                                .frame(width: 28, height: 28)

                            if isSelected {
                                Circle()
                                    .stroke(Color.selectionAccent, lineWidth: 2)
                                    .frame(width: 36, height: 36)
                            }
                        }
                        .frame(width: 38, height: 38)
                    }
                    .buttonStyle(PaperButtonStyle())
                    .accessibilityLabel("Use \(palette.rawValue) color")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .paperSurface(fill: Color.surfaceMuted, stroke: Color.line, shadow: false)
        }
    }

    // MARK: - Danger Zone Section
    @ViewBuilder
    private var dangerZoneSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Danger Zone")
                .font(.organicMono(10, weight: .medium))
                .foregroundStyle(Color.destructive)
                .textCase(.uppercase)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Reassign Remaining Tasks")
                            .font(.editorialSans(13, weight: .medium))
                            .foregroundStyle(Color.inkPrimary)
                        Text("Tasks will be moved before deletion.")
                            .font(.editorialSans(11))
                            .foregroundStyle(Color.inkSecondary)
                    }

                    Spacer()

                    Picker("", selection: $reassignmentProject) {
                        ForEach(deletionDestinations, id: \.self) { title in
                            Text(title).tag(title)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(maxWidth: 140)
                }

                Divider()
                    .overlay(Color.softLine)

                Button(role: .destructive) {
                    confirmsDeletion = true
                } label: {
                    HStack {
                        Image(systemName: "trash")
                        Text("Delete \"\(sourceProject ?? "Project")\"")
                    }
                    .font(.editorialSans(13, weight: .medium))
                    .foregroundStyle(Color.destructive)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Color.warningSurface)
                    .clipShape(RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous)
                            .stroke(Color.destructiveStroke, lineWidth: PaperTheme.borderWidth)
                    )
                }
                .buttonStyle(PaperButtonStyle())
                .disabled(isWorking)
            }
            .padding(12)
            .paperSurface(fill: Color.surfaceMuted, stroke: Color.line, shadow: false)
        }
    }

    // MARK: - Error Section
    @ViewBuilder
    private func errorSection(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.warning)
            Text(message)
                .font(.editorialSans(12))
                .foregroundStyle(Color.inkPrimary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.warningSurface)
        .clipShape(RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
    }

    // MARK: - Footer Section
    @ViewBuilder
    private var footerSection: some View {
        VStack(spacing: 16) {
            Rectangle()
                .fill(Color.softLine)
                .frame(height: PaperTheme.borderWidth)

            HStack(spacing: 12) {
                Button("Cancel") {
                    dismiss()
                }
                .font(.editorialSans(13, weight: .medium))
                .foregroundStyle(Color.inkSecondary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.surfaceMuted)
                .clipShape(RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous)
                        .stroke(Color.line, lineWidth: PaperTheme.borderWidth)
                )
                .buttonStyle(PaperButtonStyle())
                .disabled(isWorking)
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button {
                    submitPrimaryAction()
                } label: {
                    HStack(spacing: 6) {
                        if isWorking {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(isCreating ? "Create Project" : "Save Changes")
                    }
                    .font(.editorialSans(13, weight: .semibold))
                    .foregroundStyle(canSubmit ? Color.canvas : Color.disabledForeground)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(canSubmit ? Color.inkPrimary : Color.surfaceMuted)
                    .clipShape(RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous)
                            .stroke(canSubmit ? Color.clear : Color.line, lineWidth: PaperTheme.borderWidth)
                    )
                }
                .buttonStyle(PaperButtonStyle())
                .disabled(!canSubmit || isWorking)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: - Actions
    private func submitPrimaryAction() {
        guard canSubmit else { return }
        isWorking = true
        errorMessage = nil
        Task { @MainActor in
            defer { isWorking = false }
            do {
                if let sourceProject {
                    let newName = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if newName != sourceProject {
                        guard try await workspaceStore.renameProject(from: sourceProject, to: newName) else { return }
                        workspaceStore.updateProjectColor(for: newName, to: selectedPalette)
                    } else {
                        workspaceStore.updateProjectColor(for: sourceProject, to: selectedPalette)
                    }
                    onCreated?(newName)
                } else {
                    let createdName = try await workspaceStore.ensureProjectExists(named: projectName)
                    if selectedPalette != .none {
                        workspaceStore.updateProjectColor(for: createdName, to: selectedPalette)
                    }
                    onCreated?(createdName)
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func deleteProject() {
        guard let sourceProject else { return }
        isWorking = true
        errorMessage = nil
        Task { @MainActor in
            defer { isWorking = false }
            do {
                guard try await workspaceStore.deleteProject(
                    named: sourceProject,
                    reassigningTasksTo: reassignmentProject
                ) else { return }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
