import Foundation

public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let generatedAt: Date
    public let categories: [WidgetCategory]
    public let todayTasks: [WidgetTask]
    public let scheduleBlocks: [WidgetScheduleBlock]
    public let completionRing: WidgetCompletionStats

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        generatedAt: Date,
        categories: [WidgetCategory],
        todayTasks: [WidgetTask],
        scheduleBlocks: [WidgetScheduleBlock],
        completionRing: WidgetCompletionStats
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.categories = categories
        self.todayTasks = todayTasks
        self.scheduleBlocks = scheduleBlocks
        self.completionRing = completionRing
    }

    public static let empty = WidgetSnapshot(
        generatedAt: .distantPast,
        categories: [],
        todayTasks: [],
        scheduleBlocks: [],
        completionRing: WidgetCompletionStats(completed: 0, total: 0)
    )
}

public struct WidgetCategory: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let lightColorHex: String
    public let darkColorHex: String
    public let openCount: Int

    public init(id: String, name: String, lightColorHex: String, darkColorHex: String, openCount: Int) {
        self.id = id
        self.name = name
        self.lightColorHex = lightColorHex
        self.darkColorHex = darkColorHex
        self.openCount = openCount
    }
}

public struct WidgetTask: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let categoryID: String
    public let isComplete: Bool
    public let dueDate: Date?

    public init(id: String, title: String, categoryID: String, isComplete: Bool, dueDate: Date?) {
        self.id = id
        self.title = title
        self.categoryID = categoryID
        self.isComplete = isComplete
        self.dueDate = dueDate
    }
}

public struct WidgetScheduleBlock: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let categoryID: String
    public let dayIdentifier: String
    public let startTime: Date
    public let endTime: Date
    public let stripFraction: Double
    public let isComplete: Bool

    public init(
        id: String,
        title: String,
        categoryID: String,
        dayIdentifier: String,
        startTime: Date,
        endTime: Date,
        stripFraction: Double,
        isComplete: Bool
    ) {
        self.id = id
        self.title = title
        self.categoryID = categoryID
        self.dayIdentifier = dayIdentifier
        self.startTime = startTime
        self.endTime = endTime
        self.stripFraction = stripFraction
        self.isComplete = isComplete
    }
}

public struct WidgetCompletionStats: Codable, Equatable, Sendable {
    public let completed: Int
    public let total: Int

    public init(completed: Int, total: Int) {
        self.completed = completed
        self.total = total
    }
}

public extension WidgetSnapshot {
    static func placeholder(now: Date = .now) -> WidgetSnapshot {
        WidgetSnapshot(
            generatedAt: now,
            categories: [
                WidgetCategory(
                    id: "general",
                    name: "Inbox",
                    lightColorHex: CategoryColors.lightHex(for: "terracotta"),
                    darkColorHex: CategoryColors.darkHex(for: "terracotta"),
                    openCount: 2
                ),
                WidgetCategory(
                    id: "design-system",
                    name: "Design System",
                    lightColorHex: CategoryColors.lightHex(for: "matcha"),
                    darkColorHex: CategoryColors.darkHex(for: "matcha"),
                    openCount: 1
                )
            ],
            todayTasks: [
                WidgetTask(id: "placeholder-1", title: "Review the release checklist", categoryID: "general", isComplete: false, dueDate: now),
                WidgetTask(id: "placeholder-2", title: "Prepare design handoff", categoryID: "design-system", isComplete: false, dueDate: now)
            ],
            scheduleBlocks: [
                WidgetScheduleBlock(
                    id: "placeholder-block-1",
                    title: "Design review",
                    categoryID: "design-system",
                    dayIdentifier: "today",
                    startTime: now.addingTimeInterval(1_800),
                    endTime: now.addingTimeInterval(5_400),
                    stripFraction: 1,
                    isComplete: false
                )
            ],
            completionRing: WidgetCompletionStats(completed: 3, total: 5)
        )
    }
}
