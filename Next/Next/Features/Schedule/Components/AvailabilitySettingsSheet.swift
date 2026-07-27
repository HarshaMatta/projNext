import SwiftUI

/// Edits vault-backed availability. Saving delegates to WorkspaceStore, which
/// performs a coordinated conflict-checked write to `.next/settings.yaml`.
struct AvailabilitySettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: AvailabilityModel
    let onSave: (AvailabilityModel) -> Void

    init(model: AvailabilityModel, onSave: @escaping (AvailabilityModel) -> Void) {
        _model = State(initialValue: model)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Scheduling Availability")
                .font(.title2.weight(.semibold))
            Text("These preferences are stored in your vault and guide Auto-Plan. Calendar events remain read-only busy time.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Grid(alignment: .leading, verticalSpacing: 10) {
                GridRow {
                    Text("Workday")
                    StepperTimePicker(minutes: $model.workStartHour, minute: $model.workStartMinute)
                    Text("to")
                    StepperTimePicker(minutes: $model.workEndHour, minute: $model.workEndMinute)
                }
                GridRow {
                    Text("Lunch")
                    StepperTimePicker(minutes: $model.lunchStartHour, minute: $model.lunchStartMinute)
                    Stepper("\(model.lunchDurationMinutes) min", value: $model.lunchDurationMinutes, in: 0...240, step: 15)
                    EmptyView()
                }
                GridRow {
                    Text("Buffer")
                    Stepper("\(model.bufferMinutes) min", value: $model.bufferMinutes, in: 0...120, step: 5)
                    EmptyView()
                    EmptyView()
                }
            }

            HStack {
                Text("Working days")
                ForEach(Array(1...7), id: \.self) { weekday in
                    Toggle(weekdayName(weekday), isOn: weekdayBinding(weekday))
                        .toggleStyle(.button)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Protected time")
                    Spacer()
                    Button("Add") {
                        model.protectedWindows.append(.init(startMinutes: 15 * 60, endMinutes: 16 * 60))
                    }
                }
                ForEach(model.protectedWindows.indices, id: \.self) { index in
                    HStack {
                        ProtectedTimePicker(
                            startMinutes: protectedStartBinding(index),
                            endMinutes: protectedEndBinding(index)
                        )
                        Spacer()
                        Button(role: .destructive) {
                            model.protectedWindows.remove(at: index)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                Spacer()
                Button("Save") {
                    guard model.workEndMinutes > model.workStartMinutes else { return }
                    onSave(model)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.workEndMinutes <= model.workStartMinutes || model.activeWeekdayIndexes.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 620)
    }

    private func weekdayBinding(_ weekday: Int) -> Binding<Bool> {
        Binding(
            get: { model.activeWeekdayIndexes.contains(weekday) },
            set: { enabled in
                if enabled { model.activeWeekdayIndexes.insert(weekday) }
                else { model.activeWeekdayIndexes.remove(weekday) }
            }
        )
    }

    private func weekdayName(_ weekday: Int) -> String {
        Calendar.current.shortWeekdaySymbols[(weekday - 1) % 7]
    }

    private func protectedStartBinding(_ index: Int) -> Binding<Int> {
        Binding(
            get: { model.protectedWindows[index].startMinutes },
            set: { model.protectedWindows[index].startMinutes = min($0, model.protectedWindows[index].endMinutes - 15) }
        )
    }

    private func protectedEndBinding(_ index: Int) -> Binding<Int> {
        Binding(
            get: { model.protectedWindows[index].endMinutes },
            set: { model.protectedWindows[index].endMinutes = max($0, model.protectedWindows[index].startMinutes + 15) }
        )
    }
}

private struct StepperTimePicker: View {
    @Binding var hour: Int
    @Binding var minute: Int

    init(minutes hour: Binding<Int>, minute: Binding<Int>) {
        _hour = hour
        _minute = minute
    }

    var body: some View {
        HStack(spacing: 4) {
            Stepper(String(format: "%02d", hour), value: $hour, in: 0...23)
                .labelsHidden()
            Text(":")
            Stepper(String(format: "%02d", minute), value: $minute, in: 0...45, step: 15)
                .labelsHidden()
        }
    }
}

private struct ProtectedTimePicker: View {
    @Binding var startMinutes: Int
    @Binding var endMinutes: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(time(startMinutes)).frame(width: 42, alignment: .trailing)
            Stepper("", value: $startMinutes, in: 0...(23 * 60 + 45), step: 15)
                .labelsHidden()
            Text("to")
            Text(time(endMinutes)).frame(width: 42, alignment: .trailing)
            Stepper("", value: $endMinutes, in: 15...(24 * 60), step: 15)
                .labelsHidden()
        }
    }

    private func time(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}
