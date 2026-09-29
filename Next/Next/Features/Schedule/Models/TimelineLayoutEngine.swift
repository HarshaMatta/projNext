import CoreGraphics
import Foundation

nonisolated struct TimelineDropResolution: Equatable, Sendable {
    let hour: Int
    let minute: Int
    let timeWindow: String
}

nonisolated struct TimelineBlockLayout: Equatable, Sendable {
    let yOffset: CGFloat
    let height: CGFloat
    let columnIndex: Int
    let activeColumnCount: Int

    func width(in availableWidth: CGFloat) -> CGFloat {
        guard activeColumnCount > 0 else { return 0 }
        return max(availableWidth, 0) / CGFloat(activeColumnCount)
    }

    func xOffset(in availableWidth: CGFloat) -> CGFloat {
        width(in: availableWidth) * CGFloat(columnIndex)
    }
}

nonisolated struct TimelineLayoutEngine: Sendable {
    let visibleHours: [Int]
    let rowHeight: CGFloat
    let minuteGranularity: Int

    init(visibleHours: [Int], rowHeight: CGFloat, minuteGranularity: Int = 15) {
        self.visibleHours = visibleHours.sorted()
        self.rowHeight = rowHeight
        self.minuteGranularity = max(1, min(60, minuteGranularity))
    }

    func calculateYOffset(for interval: TimeIntervalBlock, totalCanvasHeight: CGFloat) -> CGFloat {
        let startMinutes = (interval.startHour * 60) + interval.startMinute
        return ScheduleTimelineLayoutMetrics.yOffset(forStartMinute: startMinutes)
    }

    func calculateHeight(for interval: TimeIntervalBlock, totalCanvasHeight: CGFloat) -> CGFloat {
        return ScheduleTimelineLayoutMetrics.height(forDurationMinutes: interval.durationInMinutes)
    }

    func resolveDrop(yOffset: CGFloat, totalCanvasHeight: CGFloat) -> TimelineDropResolution? {
        guard totalCanvasHeight > 0 else { return nil }
        
        let clampedOffset = min(max(yOffset, 0), ScheduleTimelineLayoutMetrics.totalCanvasHeight)
        let totalMinutes = ScheduleTimelineLayoutMetrics.minute(forYOffset: clampedOffset)
        
        let roundedMinutes = (totalMinutes / minuteGranularity) * minuteGranularity
        let hour = min(23, roundedMinutes / 60)
        let minute = min(59, roundedMinutes % 60)
        
        let timeWindow = Self.timeWindow(hour: hour, minute: minute, durationMinutes: 60)
        return TimelineDropResolution(
            hour: hour,
            minute: minute,
            timeWindow: timeWindow
        )
    }

    func resolveDrop(yOffset: CGFloat) -> TimelineDropResolution? {
        guard let firstHour = visibleHours.first, let lastHour = visibleHours.last, rowHeight > 0 else {
            return nil
        }

        let totalHeight = CGFloat(visibleHours.count) * rowHeight
        let clampedOffset = min(max(yOffset, 0), max(totalHeight - 0.001, 0))
        let rawRowIndex = Int(clampedOffset / rowHeight)
        let rowIndex = min(max(rawRowIndex, 0), visibleHours.count - 1)
        let hour = min(max(firstHour + rowIndex, firstHour), lastHour)
        let offsetWithinRow = clampedOffset - (CGFloat(rowIndex) * rowHeight)
        let rawMinute = Int(offsetWithinRow / rowHeight * 60)
        let roundedMinute = min(59, (rawMinute / minuteGranularity) * minuteGranularity)

        return TimelineDropResolution(
            hour: hour,
            minute: roundedMinute,
            timeWindow: Self.timeWindow(hour: hour, minute: roundedMinute, durationMinutes: minuteGranularity)
        )
    }

    func sortedBlocks(_ blocks: [ScheduleBlock]) -> [ScheduleBlock] {
        blocks.sorted { lhs, rhs in
            let lhsStart = (lhs.interval.startHour * 60) + lhs.interval.startMinute
            let rhsStart = (rhs.interval.startHour * 60) + rhs.interval.startMinute
            if lhsStart != rhsStart {
                return lhsStart < rhsStart
            }
            if lhs.interval.durationInMinutes != rhs.interval.durationInMinutes {
                return lhs.interval.durationInMinutes > rhs.interval.durationInMinutes
            }
            return lhs.id < rhs.id
        }
    }

    func layoutParameters(
        for blocks: [ScheduleBlock],
        totalCanvasHeight: CGFloat
    ) -> [String: TimelineBlockLayout] {
        let sorted = sortedBlocks(blocks)

        var results: [String: TimelineBlockLayout] = [:]
        
        var clusters: [[ScheduleBlock]] = []
        var currentCluster: [ScheduleBlock] = []
        var currentClusterMaxEnd = 0
        
        for block in sorted {
            let start = (block.interval.startHour * 60) + block.interval.startMinute
            let end = start + block.interval.durationInMinutes
            
            if currentCluster.isEmpty {
                currentCluster.append(block)
                currentClusterMaxEnd = end
            } else if start < currentClusterMaxEnd {
                currentCluster.append(block)
                currentClusterMaxEnd = max(currentClusterMaxEnd, end)
            } else {
                clusters.append(currentCluster)
                currentCluster = [block]
                currentClusterMaxEnd = end
            }
        }
        if !currentCluster.isEmpty {
            clusters.append(currentCluster)
        }
        
        for cluster in clusters {
            var columnEndMinutes: [Int] = []
            var columnIndexByBlockID: [String: Int] = [:]

            for block in cluster {
                let start = (block.interval.startHour * 60) + block.interval.startMinute
                let end = start + block.interval.durationInMinutes

                if let availableColumn = columnEndMinutes.firstIndex(where: { start >= $0 }) {
                    columnIndexByBlockID[block.id] = availableColumn
                    columnEndMinutes[availableColumn] = end
                } else {
                    columnIndexByBlockID[block.id] = columnEndMinutes.count
                    columnEndMinutes.append(end)
                }
            }

            let activeColumnCount = columnEndMinutes.count
            for block in cluster {
                guard let columnIndex = columnIndexByBlockID[block.id] else { continue }
                results[block.id] = TimelineBlockLayout(
                    yOffset: calculateYOffset(for: block.interval, totalCanvasHeight: totalCanvasHeight),
                    height: calculateHeight(for: block.interval, totalCanvasHeight: totalCanvasHeight),
                    columnIndex: columnIndex,
                    activeColumnCount: activeColumnCount
                )
            }
        }
        
        return results
    }

    static func timeWindow(hour: Int, minute: Int, durationMinutes: Int) -> String {
        let start = (hour * 60) + minute
        let end = min(start + durationMinutes, 24 * 60)
        return "\(timeString(totalMinutes: start))-\(timeString(totalMinutes: end))"
    }

    private static func timeString(totalMinutes: Int) -> String {
        String(format: "%02d:%02d", totalMinutes / 60, totalMinutes % 60)
    }
}

extension ScheduleTimelineLayoutMetrics {
    /// The scaling factor representing points allocated per single minute.
    nonisolated static var pointsPerMinute: CGFloat {
        rowHeight / 60.0 
    }
    
    /// The layout height equivalent to a standard 15-minute time block.
    nonisolated static var fifteenMinPoints: CGFloat {
        15.0 * pointsPerMinute 
    }
    
    /// The total height of the vertical scrollable canvas (24-hour span).
    nonisolated static var totalCanvasHeight: CGFloat {
        24.0 * rowHeight 
    }
    
    /// Computes the vertical position offset for a given starting minute.
    nonisolated static func yOffset(forStartMinute minute: Int) -> CGFloat {
        CGFloat(minute) * pointsPerMinute 
    }
    
    /// Computes the layout height for a specific duration in minutes.
    nonisolated static func height(forDurationMinutes duration: Int) -> CGFloat {
        CGFloat(duration) * pointsPerMinute 
    }
    
    /// Translates a vertical position offset back into canvas minute space.
    nonisolated static func minute(forYOffset y: CGFloat) -> Int {
        guard pointsPerMinute > 0 else { return 0 }
        let result = round(y / pointsPerMinute)
        guard result.isFinite else { return 0 }
        return Int(result) 
    }
}
