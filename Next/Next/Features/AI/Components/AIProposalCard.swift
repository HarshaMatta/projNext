import SwiftUI

struct AIProposalCardView: View {
    let proposal: AITaskProposal
    @ObservedObject var workspaceStore: WorkspaceStore
    let confirm: (AITaskProposal) -> Void

    @State private var selectedItemIDs: Set<AITaskProposalItem.ID>
    @State private var isDiscarded = false

    init(
        proposal: AITaskProposal,
        workspaceStore: WorkspaceStore,
        confirm: @escaping (AITaskProposal) -> Void
    ) {
        self.proposal = proposal
        self.workspaceStore = workspaceStore
        self.confirm = confirm
        _selectedItemIDs = State(initialValue: Set(proposal.items.filter(\.isSelected).map(\.id)))
    }

    private var selectedCount: Int { selectedItemIDs.count }

    var body: some View {
        if !isDiscarded {
            VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(
                    isSchedulingProposal ? "Proposed schedule" : "Proposed tasks",
                    systemImage: "checkmark.square"
                )
                    .font(.organicMono(11, weight: .semibold))
                    .foregroundStyle(Color.inkMuted)

                Spacer()

                Button {
                    confirm(selectedProposal)
                } label: {
                    Text("Approve Selected (\(selectedCount))")
                        .font(.editorialSans(12, weight: .semibold))
                        .foregroundStyle(Color.inkPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.surfaceSuccess, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(selectedCount == 0 || hasInvalidSchedulingIdentity)
                .opacity(selectedCount == 0 || hasInvalidSchedulingIdentity ? 0.45 : 1)

                Button("Discard") {
                    isDiscarded = true
                }
                .font(.editorialSans(12, weight: .medium))
                .foregroundStyle(Color.inkSecondary)
                .buttonStyle(.plain)
            }

            VStack(spacing: 0) {
                ForEach(proposal.items) { item in
                    proposalRow(item)
                    if item.id != proposal.items.last?.id {
                        Divider().overlay(PaperTheme.softLine)
                    }
                }
            }
            .paperSurface(fill: Color.surfaceMuted, stroke: PaperTheme.softLine, shadow: false)
            }
            .padding(12)
            .background(Color.surfaceEditor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(PaperTheme.softLine, lineWidth: 0.5)
            }
        }
    }

    private func proposalRow(_ item: AITaskProposalItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: selectionBinding(for: item.id))
                .labelsHidden()
                #if os(macOS)
                .toggleStyle(.checkbox)
                #else
                .toggleStyle(.switch)
                #endif

            VStack(alignment: .leading, spacing: 5) {
                Text(item.displayText)
                    .font(.editorialSans(14, weight: .semibold))
                    .foregroundStyle(Color.inkPrimary)

                HStack(spacing: 6) {
                    Text(item.targetProject)
                        .font(.organicMono(10, weight: .medium))
                        .foregroundStyle(Color.inkSecondary)

                    if isNewProject(item.targetProject) {
                        Text("✨ New Project")
                            .font(.organicMono(10, weight: .semibold))
                            .foregroundStyle(Color.inkPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.surfaceSuccess, in: Capsule())
                    }

                    if let date = date(from: item.proposedTaskLine) {
                        Text(date)
                            .font(.organicMono(10, weight: .medium))
                            .foregroundStyle(Color.inkSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.surfaceAccentSelected, in: Capsule())
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
    }

    private var selectedProposal: AITaskProposal {
        AITaskProposal(
            id: proposal.id,
            items: proposal.items.map {
                AITaskProposalItem(
                    id: $0.id,
                    displayText: $0.displayText,
                    proposedTaskLine: $0.proposedTaskLine,
                    preferredProjectTitle: $0.preferredProjectTitle,
                    isSelected: selectedItemIDs.contains($0.id),
                    operation: $0.operation,
                    sourceStableID: $0.sourceStableID
                )
            }
        )
    }

    private var isSchedulingProposal: Bool {
        proposal.items.allSatisfy { $0.operation == .scheduleExisting }
    }

    private var hasInvalidSchedulingIdentity: Bool {
        let selectedItems = proposal.items.filter { selectedItemIDs.contains($0.id) }
        guard selectedItems.allSatisfy({ $0.operation == .scheduleExisting }) else { return false }
        let currentIDs = Dictionary(grouping: workspaceStore.aiRoutableTasks) { $0.stableID ?? "" }
        return selectedItems.contains { item in
            guard let stableID = item.sourceStableID else { return true }
            return currentIDs[stableID]?.count != 1
        }
    }

    private func selectionBinding(for itemID: AITaskProposalItem.ID) -> Binding<Bool> {
        Binding(
            get: { selectedItemIDs.contains(itemID) },
            set: { isSelected in
                if isSelected { selectedItemIDs.insert(itemID) }
                else { selectedItemIDs.remove(itemID) }
            }
        )
    }

    private func isNewProject(_ project: String) -> Bool {
        project != "General" && !workspaceStore.projects.contains {
            $0.title.caseInsensitiveCompare(project) == .orderedSame
        }
    }

    private func date(from taskLine: String) -> String? {
        guard let match = taskLine.range(of: #"\[date:\s*([^\]]+)\]"#, options: .regularExpression) else { return nil }
        return String(taskLine[match])
            .replacingOccurrences(of: "[date:", with: "")
            .replacingOccurrences(of: "]", with: "")
            .normalizedWhitespace()
    }
}
