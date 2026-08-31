import SwiftUI

nonisolated enum SchedulingProposalIdentityIssue: Equatable, Sendable {
    case missingStableID
    case missingTask
    case ambiguousTask

    var message: String {
        switch self {
        case .missingStableID: "A selected task is missing its stable identity. Regenerate the proposal."
        case .missingTask: "A selected task no longer exists. Regenerate the proposal."
        case .ambiguousTask: "A selected task identity is ambiguous. Repair duplicate IDs and regenerate the proposal."
        }
    }
}

nonisolated enum SchedulingProposalIdentityValidator {
    static func issue(for selectedItems: [AITaskProposalItem], currentTasks: [TaskItem]) -> SchedulingProposalIdentityIssue? {
        guard !selectedItems.isEmpty,
              selectedItems.allSatisfy({
                  $0.operation == .scheduleExisting ||
                  $0.operation == .completeExisting ||
                  $0.operation == .reopenExisting
              }) else { return nil }
        let currentIDs = Dictionary(grouping: currentTasks) { $0.stableID ?? "" }
        for item in selectedItems {
            guard let stableID = item.sourceStableID, !stableID.isEmpty else { return .missingStableID }
            let matchCount = currentIDs[stableID]?.count ?? 0
            if matchCount == 0 { return .missingTask }
            if matchCount > 1 { return .ambiguousTask }
        }
        return nil
    }
}

private enum AIProposalCardFormatters {
    static let isoDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static let displayDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = .current
        formatter.dateFormat = "EEE, MMM d"
        return formatter
    }()
}

private struct ProposalCardShape: InsettableShape {
    var radius: CGFloat
    var insetAmount: CGFloat = 0

    func path(in bounds: CGRect) -> Path {
        let rect = bounds.insetBy(dx: insetAmount, dy: insetAmount)
        let radius = min(radius, rect.width / 2, rect.height / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + radius), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> ProposalCardShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

struct AIProposalSummaryCard: View {
    let proposal: AITaskProposal
    @ObservedObject var workspaceStore: WorkspaceStore
    let review: () -> Void
    let discard: () -> Void

    private var presentation: AIProposalPresentation {
        AIProposalPresentation(
            proposal: proposal,
            knownProjects: workspaceStore.projectTitles,
            currentTasks: workspaceStore.aiRoutableTasks
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 10) {
                Text(presentation.eyebrow)
                    .font(.organicMono(10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Color.accentProposed)
                Spacer(minLength: 8)
                AIProposalStatusPill(status: presentation.status)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(presentation.title)
                    .font(.literarySerif(16, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                    .lineLimit(2)
                Text(presentation.subtitle)
                    .font(.editorialSans(12.5))
                    .foregroundStyle(Color.inkSecondary)
                    .lineLimit(1)
                if !presentation.preview.isEmpty {
                    Text(presentation.preview)
                        .font(.editorialSans(12, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                        .lineLimit(1)
                }
            }

            if proposal.disposition == .pending {
                HStack(spacing: 8) {
                    Button("Review & approve", action: review)
                        .font(.editorialSans(12, weight: .bold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(Color.accentProposed, in: RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
                        .buttonStyle(.plain)

                    Button("Dismiss", action: discard)
                        .font(.editorialSans(12, weight: .semibold))
                        .foregroundStyle(Color.inkSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .contentShape(RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
                        .paperControlBorder(RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
                        .buttonStyle(.plain)
                }
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, 13)
        .padding(.vertical, 13)
        .background(ProposalCardShape(radius: PaperTheme.proposalCornerRadius).fill(Color.surfaceElevated))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.accentProposed)
                .frame(width: PaperTheme.proposalAccentWidth)
                .allowsHitTesting(false)
        }
        .overlay {
            ProposalCardShape(radius: PaperTheme.proposalCornerRadius)
                .strokeBorder(PaperTheme.softLine, lineWidth: PaperTheme.borderWidth)
                .allowsHitTesting(false)
        }
        .shadow(color: PaperTheme.shadow, radius: 2, x: 0, y: 1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai.proposal.summary")
    }
}

struct AIProposalCardView: View {
    let proposal: AITaskProposal
    @ObservedObject var workspaceStore: WorkspaceStore
    let confirm: (AITaskProposal) async -> Bool
    let regenerate: () async -> Bool
    let close: () -> Void

    var onboardingManager: OnboardingManager? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedItemIDs: Set<AITaskProposalItem.ID>
    @State private var isConfirming = false
    @State private var isRegenerating = false

    init(
        proposal: AITaskProposal,
        workspaceStore: WorkspaceStore,
        confirm: @escaping (AITaskProposal) async -> Bool,
        regenerate: @escaping () async -> Bool,
        close: @escaping () -> Void,
        onboardingManager: OnboardingManager? = nil
    ) {
        self.proposal = proposal
        self.workspaceStore = workspaceStore
        self.confirm = confirm
        self.regenerate = regenerate
        self.close = close
        self.onboardingManager = onboardingManager

        let presentation = AIProposalPresentation(
            proposal: proposal,
            knownProjects: workspaceStore.projectTitles,
            currentTasks: workspaceStore.aiRoutableTasks
        )
        let initiallySelected = Set(proposal.items.filter(\.isSelected).map(\.id))
        _selectedItemIDs = State(initialValue: initiallySelected.intersection(presentation.approvableItemIDs))
    }

    private var presentation: AIProposalPresentation {
        AIProposalPresentation(
            proposal: proposal,
            knownProjects: workspaceStore.projectTitles,
            currentTasks: workspaceStore.aiRoutableTasks
        )
    }

    private var validSelectedItemIDs: Set<UUID> {
        selectedItemIDs.intersection(presentation.approvableItemIDs)
    }

    private var approveDisabled: Bool {
        validSelectedItemIDs.isEmpty || presentation.hasProposalWideBlocker || isConfirming || isRegenerating
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(presentation.proposalWideIssues) { issue in
                        warningLine(issue.message, isBlocking: issue.severity == .blocking)
                    }
                    VStack(spacing: 8) {
                        ForEach(proposal.items) { item in
                            reviewRow(item)
                        }
                    }
                }
                .padding(18)
            }
            footer
        }
        .background(Color.canvas)
        .animation(PaperMotion.animation(PaperMotion.cascade, reduceMotion: reduceMotion), value: selectedItemIDs)
        .accessibilityIdentifier("ai.proposal.review")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(presentation.eyebrow)
                    .font(.organicMono(10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Color.accentProposed)
                Text(presentation.title)
                    .font(.literarySerif(22, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)
                Text(presentation.subtitle)
                    .font(.editorialSans(12.5))
                    .foregroundStyle(Color.inkSecondary)
            }
            Spacer(minLength: 12)
            AIProposalStatusPill(status: presentation.status)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.editorialSans(12, weight: .bold))
                    .foregroundStyle(Color.inkSecondary)
                    .frame(width: 28, height: 28)
                    .paperControlBorder(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close proposal review")
        }
        .padding(18)
        .background(Color.surfaceElevated)
        .overlay(alignment: .bottom) {
            Rectangle().fill(PaperTheme.softLine).frame(height: PaperTheme.borderWidth)
        }
    }

    private func reviewRow(_ item: AITaskProposalItem) -> some View {
        let itemIssues = presentation.issuesByItemID[item.id] ?? []
        let isBlocking = itemIssues.contains { $0.severity == .blocking }

        return HStack(alignment: .top, spacing: 0) {
            if !itemIssues.isEmpty {
                Rectangle()
                    .fill(isBlocking ? Color.warning : Color.accentProposed)
                    .frame(width: PaperTheme.proposalAccentWidth)
            }
            HStack(alignment: .top, spacing: 10) {
                Toggle("", isOn: selectionBinding(for: item.id))
                    .labelsHidden()
                    .disabled(isBlocking || proposal.disposition != .pending)
                    .toggleStyle(.paperCheckbox)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.displayText)
                        .font(.editorialSans(13.5, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                    Text(metadata(for: item))
                        .font(.organicMono(11, weight: .medium))
                        .foregroundStyle(Color.inkMuted)
                    ForEach(itemIssues) { issue in
                        warningLine(
                            issue.message + (issue.severity == .blocking
                                ? " This row is excluded and cannot be approved."
                                : " Uncheck it to exclude it from approval."),
                            isBlocking: issue.severity == .blocking
                        )
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
        }
        .background(itemIssues.isEmpty ? Color.surface : Color.warningSurface)
        .clipShape(RoundedRectangle(cornerRadius: PaperTheme.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: PaperTheme.cornerRadius, style: .continuous)
                .stroke(itemIssues.isEmpty ? PaperTheme.softLine : Color.warning.opacity(0.45), lineWidth: PaperTheme.borderWidth)
                .allowsHitTesting(false)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                isRegenerating = true
                Task { @MainActor in
                    let succeeded = await regenerate()
                    isRegenerating = false
                    if succeeded { close() }
                }
            } label: {
                Label(isRegenerating ? "Regenerating…" : "Regenerate proposal", systemImage: "arrow.clockwise")
                    .font(.editorialSans(12, weight: .semibold))
                    .foregroundStyle(Color.inkSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .paperControlBorder(RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isConfirming || isRegenerating || proposal.disposition != .pending)

            Spacer(minLength: 8)

            Button {
                isConfirming = true
                Task { @MainActor in
                    let succeeded = await confirm(selectedProposal)
                    isConfirming = false
                    if succeeded {
                        onboardingManager?.notifyAIProposalApproved()
                        close()
                    }
                }
            } label: {
                Text(approveLabel)
                    .font(.editorialSans(12, weight: .bold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(approveDisabled ? Color.inkMuted : Color.accentProposed, in: RoundedRectangle(cornerRadius: PaperTheme.controlCornerRadius, style: .continuous))
            }
            .spotlightTarget(.aiProposalGeneration)
            .buttonStyle(PaperButtonStyle(feedback: HapticFeedbackEngine.shared.composerExpansion))
            .disabled(approveDisabled || proposal.disposition != .pending)
            .opacity(approveDisabled || proposal.disposition != .pending ? 0.5 : 1)
        }
        .padding(18)
        .background(Color.surfaceElevated)
        .overlay(alignment: .top) {
            Rectangle().fill(PaperTheme.softLine).frame(height: PaperTheme.borderWidth)
        }
    }

    private var approveLabel: String {
        let count = validSelectedItemIDs.count
        return count == 1 ? "Approve 1 task" : "Approve \(count) tasks"
    }

    private var selectedProposal: AITaskProposal {
        AITaskProposal(
            id: proposal.id,
            items: proposal.items.map { item in
                AITaskProposalItem(
                    id: item.id,
                    displayText: item.displayText,
                    proposedTaskLine: item.proposedTaskLine,
                    preferredProjectTitle: item.preferredProjectTitle,
                    isSelected: validSelectedItemIDs.contains(item.id),
                    operation: item.operation,
                    sourceStableID: item.sourceStableID,
                    sourceProjectTitle: item.sourceProjectTitle,
                    destinationProjectTitle: item.destinationProjectTitle
                )
            },
            disposition: proposal.disposition,
            scopeMetadata: proposal.scopeMetadata,
            rationale: proposal.rationale,
            provenance: proposal.provenance,
            validationIssues: presentation.issues,
            createdAt: proposal.createdAt,
            updatedAt: .now
        )
    }

    private func selectionBinding(for itemID: UUID) -> Binding<Bool> {
        Binding(
            get: { selectedItemIDs.contains(itemID) },
            set: { selected in
                if selected { selectedItemIDs.insert(itemID) }
                else { selectedItemIDs.remove(itemID) }
            }
        )
    }

    @ViewBuilder
    private func warningLine(_ text: String, isBlocking: Bool) -> some View {
        Label(text, systemImage: isBlocking ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
            .font(.editorialSans(11, weight: .medium))
            .foregroundStyle(Color.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func metadata(for item: AITaskProposalItem) -> String {
        guard !item.operation.isProjectMutation else { return "Project change" }
        if let date = date(from: item.proposedTaskLine) {
            return "\(item.targetProject) · \(formatHumanReadableDate(date))"
        }
        return item.targetProject
    }

    private func formatHumanReadableDate(_ rawDate: String) -> String {
        let clean = rawDate.normalizedWhitespace()
        if let date = AIProposalCardFormatters.isoDate.date(from: clean) {
            return AIProposalCardFormatters.displayDate.string(from: date)
        }
        return clean
    }

    private func date(from taskLine: String) -> String? {
        guard let match = taskLine.range(of: #"\[date:\s*([^\]]+)\]"#, options: .regularExpression) else { return nil }
        return String(taskLine[match])
            .replacingOccurrences(of: "[date:", with: "")
            .replacingOccurrences(of: "]", with: "")
            .normalizedWhitespace()
    }
}

private struct AIProposalStatusPill: View {
    let status: AIProposalStatus

    var body: some View {
        Text(status.label)
            .font(.organicMono(10, weight: .bold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(background, in: Capsule())
            .lineLimit(1)
    }

    private var foreground: Color {
        switch status {
        case .ready: Color.inkPrimary
        case .needsReview: Color.warning
        case .applied, .dismissed: Color.inkSecondary
        }
    }

    private var background: Color {
        switch status {
        case .ready: Color.surfaceSuccess
        case .needsReview: Color.warningSurface
        case .applied, .dismissed: Color.surfaceMuted
        }
    }
}
