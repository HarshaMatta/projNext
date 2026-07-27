import SwiftUI

/// Review-before-commit surface for automatic week planning. It intentionally
/// owns only an in-memory proposal; all vault mutation stays behind applyBatch.
struct WeekPlanPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var proposal: WeekPlanProposal

    let weekDates: [String]
    let existingSchedule: [String: [ScheduleBlock]]
    let availability: AvailabilityModel
    let onApply: ([BatchTaskMutationRequest]) async -> Bool
    let onReplan: () -> Void

    init(
        proposal: WeekPlanProposal,
        weekDates: [String],
        existingSchedule: [String: [ScheduleBlock]],
        availability: AvailabilityModel,
        onApply: @escaping ([BatchTaskMutationRequest]) async -> Bool,
        onReplan: @escaping () -> Void
    ) {
        _proposal = State(initialValue: proposal)
        self.weekDates = weekDates
        self.existingSchedule = existingSchedule
        self.availability = availability
        self.onApply = onApply
        self.onReplan = onReplan
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Review Week Plan")
                        .font(.title2.weight(.semibold))
                    Text("Nothing is written until you apply the selected placements.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(proposal.selectedCount) selected")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            weekOverview

            List {
                ForEach($proposal.placements) { $placement in
                    PlacementEditor(
                        placement: $placement,
                        weekDates: weekDates,
                        updatePlacement: { date, time in
                            proposal.updatePlacement(
                                id: placement.id,
                                scheduledDate: date,
                                scheduledTimeWindow: time
                            )
                        },
                        issue: validationIssues[placement.id]
                    )
                }
            }
            .listStyle(.inset)

            HStack {
                Button("Reject", role: .cancel) { dismiss() }
                Button("Re-plan") {
                    onReplan()
                    dismiss()
                }
                Spacer()
                Button("Apply \(proposal.selectedCount) Placement\(proposal.selectedCount == 1 ? "" : "s")") {
                    let requests = proposal.selectedRequests
                    Task {
                        if await onApply(requests) {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(proposal.selectedCount == 0 || !validationIssues.isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 680, minHeight: 520)
    }

    private var weekOverview: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(weekDates, id: \.self) { date in
                    WeekPlanDayColumn(
                        label: dayLabel(for: date),
                        date: date,
                        placements: proposal.placements.filter { $0.scheduledDate == date && $0.isIncluded },
                        onMove: { placementID, destinationDate in
                            guard let placement = proposal.placements.first(where: { $0.id == placementID }) else { return }
                            proposal.updatePlacement(
                                id: placementID,
                                scheduledDate: destinationDate,
                                scheduledTimeWindow: placement.scheduledTimeWindow
                            )
                        }
                    )
                }
            }
        }
    }

    private var validationIssues: [String: String] {
        proposal.validationIssues(existingSchedule: existingSchedule, availability: availability)
    }

    private func dayLabel(for date: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        guard let value = formatter.date(from: date) else { return date }
        formatter.dateFormat = "EEE d"
        return formatter.string(from: value)
    }
}

private struct WeekPlanDayColumn: View {
    let label: String
    let date: String
    let placements: [WeekPlanProposal.Placement]
    let onMove: (String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(placements) { placement in
                PlacementChip(
                    id: placement.id,
                    timeWindow: placement.scheduledTimeWindow,
                    title: placement.taskTitle
                )
            }
            Spacer(minLength: 0)
        }
        .frame(width: 145, alignment: .topLeading)
        .frame(minHeight: 96, alignment: .topLeading)
        .padding(8)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        .dropDestination(for: String.self) { identifiers, _ in
            guard let identifier = identifiers.first else { return false }
            onMove(identifier, date)
            return true
        }
    }
}

private struct PlacementChip: View {
    let id: String
    let timeWindow: String
    let title: String

    var body: some View {
        Text(timeWindow + "  " + title)
            .font(.caption2)
            .lineLimit(2)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            .draggable(id)
    }
}

private struct PlacementEditor: View {
    @Binding var placement: WeekPlanProposal.Placement
    let weekDates: [String]
    let updatePlacement: (String, String) -> Void
    let issue: String?

    @State private var timeWindow: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $placement.isIncluded) {
                Text(placement.taskTitle)
                    .font(.body.weight(.medium))
            }

            HStack {
                Picker("Day", selection: dateBinding) {
                    ForEach(weekDates, id: \.self) { date in
                        Text(date).tag(date)
                    }
                }
                .labelsHidden()
                .disabled(!placement.isIncluded)

                TextField("09:00-10:00", text: timeBinding)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 130)
                    .disabled(!placement.isIncluded)
            }
            .font(.caption)
            if let issue, placement.isIncluded {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 3)
        .onAppear { timeWindow = placement.scheduledTimeWindow }
    }

    private var dateBinding: Binding<String> {
        Binding(
            get: { placement.scheduledDate },
            set: { updatePlacement($0, timeWindow) }
        )
    }

    private var timeBinding: Binding<String> {
        Binding(
            get: { timeWindow },
            set: { newValue in
                timeWindow = newValue
                if TimeIntervalBlock(rawValue: newValue).rawValue == newValue.normalizedWhitespace() {
                    updatePlacement(placement.scheduledDate, newValue)
                }
            }
        )
    }
}
