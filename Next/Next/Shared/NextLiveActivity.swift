import Foundation
#if canImport(ActivityKit) && os(iOS)
import ActivityKit

struct NextActivityAttributes: ActivityAttributes {
    var taskStableID: String
    /// Static data set when the activity starts.
    struct ContentState: Codable, Hashable {
        var taskTitle: String
        var projectTitle: String
        var remainingMinutes: Int
        var endDate: Date
    }
}
#endif
