import Foundation

let scheduleWorkspaceCoordinateSpace = "schedule-workspace-coordinate-space"

struct ScheduleDay: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let date: String

    // Cached formatters — upcoming() is called on every schedule render pass;
    // allocating two DateFormatters per call at ~170µs each adds up quickly.
    private static let isoFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let titleFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = .current
        f.dateFormat = "EEEE MMM d"
        return f
    }()

    static func upcoming(count: Int = 3, calendar: Calendar = .current) -> [ScheduleDay] {
        let today = calendar.startOfDay(for: .now)

        return (0..<count).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return ScheduleDay(
                title: titleFormatter.string(from: date),
                date: isoFormatter.string(from: date)
            )
        }
    }
}

nonisolated struct StagingTaskGroup: Identifiable, Sendable {
    let id = UUID()
    let header: String
    let tasks: [TaskItem]

    static let backlogHeader = "Backlog"

    static func header(for index: Int) -> String {
        switch index {
        case 0: "Day 1 (Today)"
        case 1: "Day 2 (Tomorrow)"
        default: "Day \(index + 1)"
        }
    }

    static func laterHeader(for date: String) -> String {
        "Later • \(date)"
    }
}

enum BottomSheetDetent: Equatable, Sendable {
    case collapsed
    case expanded
    case superExpanded

    static let collapsedHeight: CGFloat = 142
    static let expandedHeight: CGFloat = 360

    static func superExpandedHeight(for availableHeight: CGFloat) -> CGFloat {
        min(600, availableHeight * 0.8)
    }

    static func clampedHeight(_ proposedHeight: CGFloat, availableHeight: CGFloat) -> CGFloat {
        min(max(proposedHeight, collapsedHeight), superExpandedHeight(for: availableHeight))
    }

    static func resolvedDetent(for proposedHeight: CGFloat, availableHeight: CGFloat) -> BottomSheetDetent {
        let detents: [BottomSheetDetent] = [.collapsed, .expanded, .superExpanded]
        return detents.min { lhs, rhs in
            abs(lhs.height(for: availableHeight) - proposedHeight) < abs(rhs.height(for: availableHeight) - proposedHeight)
        } ?? .expanded
    }

    func height(for availableHeight: CGFloat) -> CGFloat {
        switch self {
        case .collapsed: Self.collapsedHeight
        case .expanded: Self.expandedHeight
        case .superExpanded: Self.superExpandedHeight(for: availableHeight)
        }
    }

    var nextExpandedDetent: BottomSheetDetent {
        switch self {
        case .collapsed: .expanded
        case .expanded: .superExpanded
        case .superExpanded: .collapsed
        }
    }

    var previousDetent: BottomSheetDetent {
        switch self {
        case .collapsed: .collapsed
        case .expanded: .collapsed
        case .superExpanded: .expanded
        }
    }
}

enum ScheduleSpan: String, CaseIterable, Identifiable, Sendable {
    case oneDay
    case twoDay
    case threeDay
    case week

    var id: String { rawValue }

    var title: String {
        switch self {
        case .oneDay: "1-Day"
        case .twoDay: "2-Day"
        case .threeDay: "3-Day"
        case .week: "Week"
        }
    }

    var pickerLabel: String {
        switch self {
        case .oneDay: "1"
        case .twoDay: "2"
        case .threeDay: "3"
        case .week: "7"
        }
    }

    var columnCount: Int {
        switch self {
        case .oneDay: 1
        case .twoDay: 2
        case .threeDay: 3
        case .week: 7
        }
    }
}

nonisolated enum ScheduleTimelineLayoutMetrics {
    static let rowHeight: CGFloat = 72
    static let timeGutterWidth: CGFloat = 45 // 45pt
    static let rulerGap: CGFloat = 12       // Spacing between time ruler and grid columns (12pt)
    static let panelPadding: CGFloat = 6
    static let columnSpacing: CGFloat = 12  // 12pt spacing in HStack
    static let dayHeaderHeight: CGFloat = 42

    static func dayColumnWidth(screenWidth: CGFloat, columnCount: Int) -> CGFloat {
        guard screenWidth.isFinite, screenWidth > 0 else { return 80 }
        let outerPadding = panelPadding * 2
        let totalSpacesWidth = CGFloat(columnCount) * columnSpacing
        let totalNonColumnWidth = outerPadding + timeGutterWidth + totalSpacesWidth
        let availableWidthForColumns = screenWidth - totalNonColumnWidth
        let computedWidth = availableWidthForColumns / CGFloat(max(columnCount, 1))
        guard computedWidth.isFinite else { return 80 }
        return max(computedWidth, 50)
    }
}

enum BlockEditState: Equatable, Sendable {
    case idle
    case pressing
    case lifted
}

enum ScheduleCoordinateSpace: Hashable, Sendable {
    case canvas
}
