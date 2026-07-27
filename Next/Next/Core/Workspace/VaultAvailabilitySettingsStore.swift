import Foundation

/// Portable, human-readable scheduling preferences. This is configuration metadata,
/// not a task database; task Markdown remains canonical.
nonisolated enum VaultAvailabilitySettingsStore {
    static let relativePath = ".next/settings.yaml"

    static func settingsURL(for rootURL: URL) -> URL {
        rootURL.appendingPathComponent(relativePath)
    }

    static func load(from rootURL: URL) throws -> AvailabilityModel {
        let url = settingsURL(for: rootURL)
        guard FileManager.default.fileExists(atPath: url.path) else { return .default }
        let contents = try String(contentsOf: url, encoding: .utf8)
        var values: [String: String] = [:]
        for line in contents.components(separatedBy: .newlines) {
            guard let separator = line.firstIndex(of: ":") else { continue }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            values[key] = value
        }

        func time(_ key: String, fallback: Int) -> Int {
            guard let value = values[key] else { return fallback }
            let pieces = value.split(separator: ":")
            guard pieces.count == 2, let hour = Int(pieces[0]), let minute = Int(pieces[1]),
                  (0..<24).contains(hour), (0..<60).contains(minute) else { return fallback }
            return hour * 60 + minute
        }

        let defaults = AvailabilityModel.default
        let workStart = time("workStart", fallback: defaults.workStartMinutes)
        let workEnd = time("workEnd", fallback: defaults.workEndMinutes)
        let lunchStart = time("lunchStart", fallback: defaults.lunchStartMinutes)
        let weekdays = Set((values["activeWeekdays"] ?? "2,3,4,5,6")
            .split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .filter { (1...7).contains($0) })
        let windows = (values["protectedWindows"] ?? "")
            .split(separator: ",")
            .compactMap { token -> AvailabilityModel.ProtectedWindow? in
                let pieces = token.split(separator: "-")
                guard pieces.count == 2 else { return nil }
                func minutes(_ value: Substring) -> Int? {
                    let parts = value.trimmingCharacters(in: .whitespaces).split(separator: ":")
                    guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
                          (0..<24).contains(h), (0..<60).contains(m) else { return nil }
                    return h * 60 + m
                }
                guard let start = minutes(pieces[0]), let end = minutes(pieces[1]), end > start else { return nil }
                return .init(startMinutes: start, endMinutes: end)
            }

        return AvailabilityModel(
            workStartHour: workStart / 60,
            workStartMinute: workStart % 60,
            workEndHour: workEnd / 60,
            workEndMinute: workEnd % 60,
            lunchStartHour: lunchStart / 60,
            lunchStartMinute: lunchStart % 60,
            lunchDurationMinutes: Int(values["lunchDurationMinutes"] ?? "") ?? defaults.lunchDurationMinutes,
            activeWeekdayIndexes: weekdays.isEmpty ? defaults.activeWeekdayIndexes : weekdays,
            bufferMinutes: Int(values["bufferMinutes"] ?? "") ?? 0,
            protectedWindows: windows,
            defaultTimeZoneIdentifier: values["timezone"] ?? TimeZone.current.identifier
        )
    }

    static func encoded(_ model: AvailabilityModel) -> String {
        func time(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
        let protectedValue = model.protectedWindows
            .map { "\(time($0.startMinutes))-\(time($0.endMinutes))" }
            .joined(separator: ",")
        return [
            "version: 1",
            "timezone: \(model.defaultTimeZoneIdentifier)",
            "workStart: \(time(model.workStartMinutes))",
            "workEnd: \(time(model.workEndMinutes))",
            "lunchStart: \(time(model.lunchStartMinutes))",
            "lunchDurationMinutes: \(model.lunchDurationMinutes)",
            "activeWeekdays: \(model.activeWeekdayIndexes.sorted().map(String.init).joined(separator: ","))",
            "bufferMinutes: \(model.bufferMinutes)",
            "protectedWindows: \(protectedValue)",
            ""
        ].joined(separator: "\n")
    }
}
