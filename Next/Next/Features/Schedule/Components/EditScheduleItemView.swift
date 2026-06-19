import SwiftUI

struct EditScheduleItemView: View {
    let block: ScheduleBlock
    let task: TaskItem?
    @Environment(\.dismiss) private var dismiss
    
    @State private var title: String
    @State private var targetDate: Date
    @State private var startTime: Date
    @State private var endTime: Date
    
    private let pressedCotton = Color(red: 250/255, green: 248/255, blue: 245/255)
    private let charcoalWalnut = Color(red: 44/255, green: 40/255, blue: 37/255)
    
    init(block: ScheduleBlock, task: TaskItem?) {
        self.block = block
        self.task = task
        
        _title = State(initialValue: block.title)
        
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let date = task?.scheduledDate.flatMap { formatter.date(from: $0) } ?? Date()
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
                    .foregroundColor(charcoalWalnut)
                Spacer()
                Button("Delete") {
                    TaskMutationService.shared.removeTaskTiming(for: block)
                    dismiss()
                }
                .font(.editorialSans(14, weight: .semibold))
                .foregroundColor(.red)
            }
            .padding(.bottom, 8)
            
            VStack(alignment: .leading, spacing: 6) {
                Text("Title")
                    .font(.editorialSans(12, weight: .bold))
                    .foregroundColor(charcoalWalnut.opacity(0.6))
                TextField("Task title", text: $title)
                    .font(.editorialSans(16))
                    .foregroundColor(charcoalWalnut)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .background(Color.white)
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(charcoalWalnut.opacity(0.12), lineWidth: 1)
                    )
            }
            
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Date")
                        .font(.editorialSans(12, weight: .bold))
                        .foregroundColor(charcoalWalnut.opacity(0.6))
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
                        .foregroundColor(charcoalWalnut.opacity(0.6))
                    DatePicker("", selection: $startTime, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.compact)
                        .labelsHidden()
                }
                
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ends")
                        .font(.editorialSans(12, weight: .bold))
                        .foregroundColor(charcoalWalnut.opacity(0.6))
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
                .foregroundColor(charcoalWalnut.opacity(0.6))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.white)
                .cornerRadius(12)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(charcoalWalnut.opacity(0.12), lineWidth: 1)
                )
                
                Button("Save") {
                    let calendar = Calendar.current
                    let startH = calendar.component(.hour, from: startTime)
                    let startM = calendar.component(.minute, from: startTime)
                    let endH = calendar.component(.hour, from: endTime)
                    let endM = calendar.component(.minute, from: endTime)
                    
                    let interval = TimeIntervalBlock(startHour: startH, startMinute: startM, endHour: endH, endMinute: endM)
                    
                    let dateFormatter = DateFormatter()
                    dateFormatter.dateFormat = "yyyy-MM-dd"
                    let dateStr = dateFormatter.string(from: targetDate)
                    
                    TaskMutationService.shared.updateTaskProperties(
                        for: block,
                        newDescription: title,
                        newDate: dateStr,
                        newInterval: interval
                    )
                    dismiss()
                }
                .font(.editorialSans(16, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(charcoalWalnut)
                .cornerRadius(12)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(pressedCotton)
    }
}
