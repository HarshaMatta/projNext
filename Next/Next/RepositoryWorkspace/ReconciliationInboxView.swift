import SwiftUI
import NextDomain

struct ReconciliationInboxView: View {
    @ObservedObject var model: RepositoryWorkspaceModel
    @Environment(\.scenePhase) private var scenePhase

    private struct Formatters {
        static let displayFormatter: DateFormatter = {
            let f = DateFormatter()
            f.dateStyle = .medium
            f.timeStyle = .short
            f.timeZone = TimeZone(secondsFromGMT: 0)
            return f
        }()
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .foregroundStyle(.blue)
                    Text("Authoritative Retention: Absence from external assistant summaries never deletes or completes tasks.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("omission-protection-banner")
            }

            if !model.deadlineConflicts.isEmpty {
                Section("Conflicting Deadlines · Action Required (\(model.deadlineConflicts.count))") {
                    ForEach(model.deadlineConflicts) { conflict in
                        deadlineConflictCard(conflict)
                    }
                }
            }

            Section("Pending Assistant Proposals (\(model.proposals.filter { $0.status == .pending }.count))") {
                let pending = model.proposals.filter { $0.status == .pending }
                if pending.isEmpty {
                    Text("No pending assistant proposals")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("no-pending-proposals")
                } else {
                    ForEach(pending) { proposal in
                        proposalCard(proposal)
                    }
                }
            }

            if model.accountWorkspace {
                Section("Connected Assistants") {
                    if let rows = model.ownerConnections {
                        if rows.isEmpty { Text("No connected assistants") }
                        ForEach(rows) { ownerRow($0) }
                        if rows.count == 500 { Text("Showing the latest 500 connections.") }
                    } else if model.connectionsUnavailable {
                        Text("Connection details unavailable")
                    } else {
                        ProgressView("Loading connections")
                    }
                    Button("Refresh connections") { Task { await model.refreshConnections() } }
                }
            } else {
                Section("Connected Assistants & Sync Receipts (\(model.connectionSummaries.count))") {
                    ForEach(model.connectionSummaries) { conn in
                        connectionRow(conn)
                    }
                }
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("reconciliation-inbox")
        .task(id: scenePhase) {
            if scenePhase == .active { await model.refreshConnections() }
            else if model.accountWorkspace { model.clearConnections() }
        }
    }

    @ViewBuilder
    private func deadlineConflictCard(_ conflict: DeadlineConflict) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(conflict.taskTitle)
                    .font(.headline)
                Spacer()
                Text("From: \(conflict.sourceTitle)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Current Deadline:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(deadlineText(conflict.currentDeadline))
                        .font(.subheadline)
                        .accessibilityIdentifier("current-deadline-\(conflict.taskId.rawValue)")
                }

                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Proposed Deadline:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(deadlineText(conflict.proposedDeadline))
                        .font(.subheadline)
                        .foregroundStyle(.blue)
                        .accessibilityIdentifier("proposed-deadline-\(conflict.taskId.rawValue)")
                }
            }

            HStack(spacing: 12) {
                Button("Keep Current") {
                    Task { await model.resolveDeadlineConflict(conflict, useProposed: false) }
                }
                .buttonStyle(.bordered)
                .disabled(model.isBusy)
                .accessibilityIdentifier("keep-current-deadline-\(conflict.taskId.rawValue)")

                Button("Accept Proposed") {
                    Task { await model.resolveDeadlineConflict(conflict, useProposed: true) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isBusy)
                .accessibilityIdentifier("accept-proposed-deadline-\(conflict.taskId.rawValue)")
            }
            .padding(.top, 4)
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("conflict-card-\(conflict.taskId.rawValue)")
    }

    @ViewBuilder
    private func proposalCard(_ proposal: ProposalRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(proposal.sourceTitle)
                    .font(.subheadline)
                    .bold()
                Spacer()
                Text(proposal.createdAt.rawValue)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if !proposal.reviewReasons.isEmpty {
                HStack(spacing: 4) {
                    ForEach(proposal.reviewReasons, id: \.rawValue) { reason in
                        Text(reasonBadgeText(reason))
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.2), in: Capsule())
                            .accessibilityIdentifier("review-reason-\(reason.rawValue)")
                    }
                }
            }

            ForEach(proposal.diffs, id: \.field.rawValue) { diff in
                HStack {
                    Text("Field: \(diff.field.rawValue)")
                        .font(.caption)
                        .bold()
                    Spacer()
                    Text(jsonText(diff.proposedValue))
                        .font(.caption)
                        .foregroundStyle(.blue)
                }
            }

            if let effects = proposal.reviewedEffects {
                ForEach(Array(effects.enumerated()), id: \.offset) { _, effect in
                    Text(jsonText(effect["action"]) + " · " + jsonText(effect["entityId"]))
                    if case let .object(fields) = effect["data"] {
                        ForEach(fields.keys.sorted(), id: \.self) { field in
                            Text(field + ": " + jsonText(fields[field]))
                        }
                    }
                }
            }
            if let refusal = model.snapshot?.refusedProposalDecisions[proposal.id] {
                Text(refusal)
                Button("Dismiss decision and reload review") { Task { await model.discardRefusedDecision(proposal.id) } }
            } else if let queued = model.snapshot?.pendingProposalDecisions[proposal.id] {
                Text(queued == .accept ? "Approval pending confirmation" : "Rejection pending confirmation")
            }
            HStack(spacing: 12) {
                Button("Accept") {
                    Task { await model.decide(proposal, decision: .accept) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isBusy)
                .accessibilityIdentifier("accept-proposal-\(proposal.id.rawValue)")

                Button("Reject") {
                    Task { await model.decide(proposal, decision: .reject) }
                }
                .buttonStyle(.bordered)
                .disabled(model.isBusy)
                .accessibilityIdentifier("reject-proposal-\(proposal.id.rawValue)")
            }
            .disabled(model.snapshot?.pendingProposalDecisions[proposal.id] != nil)
            .padding(.top, 2)
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("proposal-card-\(proposal.id.rawValue)")
    }

    @ViewBuilder
    private func ownerRow(_ connection: OwnerConnection) -> some View {
        let scope = connection.grant.projects
        let names = scope.projectIds.map { id -> String in
            guard let project = model.projects.first(where: { $0.id == id }),
                  case let .project(content) = project.visibleContent else { return "Unavailable project" }
            return content.title
        }
        let locations = (scope.includeInbox ? ["Inbox"] : []) + names
        let permissions = connection.grant.capabilities.map { capability in
            switch capability {
            case "read": return "Read"
            case "routine_write": return "Routine writes"
            case "submit_proposals": return "Submit proposals"
            default: return "Other permission"
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(connection.provider == "chatgpt" ? "ChatGPT" : connection.provider.capitalized)
                    .font(.subheadline).bold()
                Spacer()
                Text(connection.active ? "Active" : "Inactive").font(.caption2).bold()
            }
            if connection.active {
                Text(locations.isEmpty ? "No projects or Inbox" : locations.joined(separator: ", ")).font(.caption)
                Text(permissions.isEmpty ? "No permissions" : permissions.joined(separator: ", ")).font(.caption)
            }
        }
        .accessibilityIdentifier("connection-row-\(connection.id.rawValue)")
    }

    private func connectionRow(_ conn: ConnectionSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(conn.title)
                    .font(.subheadline)
                    .bold()
                Spacer()
                Text(conn.healthStatus.uppercased())
                    .font(.caption2)
                    .bold()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(healthColor(conn.healthStatus).opacity(0.2), in: Capsule())
                    .foregroundStyle(healthColor(conn.healthStatus))
                    .accessibilityIdentifier("connection-health-\(conn.connectionId.rawValue)")
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last Attempted:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(conn.lastAttemptedAt?.rawValue ?? "Never")
                        .font(.caption)
                        .accessibilityIdentifier("last-attempted-\(conn.connectionId.rawValue)")
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Last Successful Sync:")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(conn.lastSuccessfulAt?.rawValue ?? "Never")
                        .font(.caption)
                        .accessibilityIdentifier("last-successful-\(conn.connectionId.rawValue)")
                }
            }

            Toggle("Auto-apply routine changes", isOn: Binding(
                get: { conn.autoAddPreference },
                set: { newValue in
                    Task { await model.toggleConnectionAutoAdd(connectionId: conn.connectionId, autoAdd: newValue) }
                }
            ))
            .font(.caption)
            .accessibilityIdentifier("toggle-auto-add-\(conn.connectionId.rawValue)")
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("connection-row-\(conn.connectionId.rawValue)")
    }

    private func deadlineText(_ due: DueValue?) -> String {
        guard let due else { return "None" }
        switch due {
        case let .date(d): return "\(d.rawValue) (date only)"
        case let .instant(i): return "\(i.rawValue) (instant)"
        }
    }

    private func reasonBadgeText(_ reason: ReviewReason) -> String {
        switch reason {
        case .deletion: return "Deletion"
        case .multiTask: return "Multi-Task"
        case .protectedField: return "Protected Field"
        case .projectChange: return "Project Move"
        case .seriesChange: return "Series Change"
        case .proposalOnlyGrant: return "Proposal Only"
        }
    }

    private func healthColor(_ status: String) -> Color {
        switch status {
        case "healthy": return .green
        case "degraded": return .orange
        case "stale": return .red
        default: return .gray
        }
    }

    private func jsonText(_ value: JSONValue?) -> String {
        guard let value else { return "null" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(value), let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "unreadable"
    }
}
