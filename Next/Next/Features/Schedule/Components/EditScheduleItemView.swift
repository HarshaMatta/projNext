import SwiftUI

struct EditScheduleItemView: View {
    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    let block: ScheduleBlock
    let task: TaskItem?
    @Environment(\.dismiss) private var dismiss
    
    @State private var title: String
    @State private var targetDate: Date
    @State private var startTime: Date
    @State private var endTime: Date
    
    init(block: ScheduleBlock, task: TaskItem?) {
        self.block = block
        self.task = task
        
        _title = State(initialValue: block.title)
        
        let date = task?.scheduledDate.flatMap { Self.isoDateFormatter.date(from: $0) } ?? Date()
        _targetDate = State(initialValue: date)
        
        let calendar = Calendar.current
        let baseDate = calendar.startOfDay(for: Date())
        let start = calendar.date(bySettingHour: block.interval.startHour, minute: block.interval.startMinute, second: 0, of: baseDate) ?? baseDate
        let end = calendar.date(bySettingHour: block.interval.endHour, minute: block.interval.endMinute, second: 0, of: baseDate) ?? baseDate
        
        _startTime = State(initialValue: start)
        _endTime = State(initialValue: end)
    }
    
    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Edit Item")
                    .font(.literarySerif(20, weight: .bold))
                    .foregroundColor(.inkPrimary)
                Spacer()
                Button("Delete") {
                    TaskMutationService.shared.removeTaskTiming(for: block)
                    dismiss()
                }
                .font(.editorialSans(14, weight: .semibold))
                .foregroundColor(.destructive)
            }
            .padding(.bottom, 8)
            
            VStack(alignment: .leading, spacing: 6) {
                Text("Title")
                    .font(.editorialSans(12, weight: .bold))
                    .foregroundColor(.inkSecondary)
                TextField("Task title", text: $title)
                    .font(.editorialSans(16))
                    .foregroundColor(.inkPrimary)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .paperSurface(fill: Color.surfaceEditor, stroke: PaperTheme.emphasisLine)
            }
            
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Date")
                        .font(.editorialSans(12, weight: .bold))
                        .foregroundColor(.inkSecondary)
                    DatePicker("", selection: $targetDate, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .labelsHidden()
                }
                
                Spacer()
            }
            
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Starts")
                        .font(.editorialSans(12, weight: .bold))
                        .foregroundColor(.inkSecondary)
                    DatePicker("", selection: $startTime, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.compact)
                        .labelsHidden()
                }
                
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ends")
                        .font(.editorialSans(12, weight: .bold))
                        .foregroundColor(.inkSecondary)
                    DatePicker("", selection: $endTime, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.compact)
                        .labelsHidden()
                }
                
                Spacer()
            }
            
            Spacer()
            
            HStack(spacing: 12) {
                Button("Cancel") {
                    dismiss()
                }
                .font(.editorialSans(16, weight: .semibold))
                .foregroundColor(.inkSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .paperSurface(fill: Color.surface, stroke: PaperTheme.emphasisLine)
                
                Button("Save") {
                    let calendar = Calendar.current
                    let startH = calendar.component(.hour, from: startTime)
                    let startM = calendar.component(.minute, from: startTime)
                    let endH = calendar.component(.hour, from: endTime)
                    let endM = calendar.component(.minute, from: endTime)
                    
                    let interval = TimeIntervalBlock(startHour: startH, startMinute: startM, endHour: endH, endMinute: endM)
                    
                    let dateStr = Self.isoDateFormatter.string(from: targetDate)
                    
                    TaskMutationService.shared.updateTaskProperties(
                        for: block,
                        newDescription: title,
                        newDate: dateStr,
                        newInterval: interval
                    )
                    dismiss()
                }
                .font(.editorialSans(16, weight: .bold))
                .foregroundColor(.surface)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .paperSurface(fill: Color.inkPrimary, stroke: PaperTheme.emphasisLine, shadow: true)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.canvas)
    }
}
