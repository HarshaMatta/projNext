import Foundation

nonisolated enum ProjectMutationError: Error, Equatable, LocalizedError, Sendable {
    case invalidName(String)
    case reservedName
    case projectNotFound(String)
    case projectAlreadyExists(String)
    case reassignmentRequired
    case sameProject
    case malformedTaskLedger(String)
    case conflictingTaskIdentity(String)
    case conflict

    var errorDescription: String? {
        switch self {
        case let .invalidName(reason): reason
        case .reservedName: "General is reserved and cannot be renamed or deleted."
        case let .projectNotFound(name): "No project named \(name) exists."
        case let .projectAlreadyExists(name): "A project named \(name) already exists."
        case .reassignmentRequired: "Choose a destination for the project's tasks before deleting it."
        case .sameProject: "The source and destination projects must be different."
        case let .malformedTaskLedger(name): "\(name) contains content that is not a valid task ledger."
        case let .conflictingTaskIdentity(identity): "Task identity \(identity) already exists in the destination project."
        case .conflict: "Project files changed outside Next. Nothing was changed."
        }
    }
}

nonisolated enum ProjectNameValidator {
    static func normalizedName(_ value: String) throws -> String {
        let name = value.normalizedWhitespace()
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .normalizedWhitespace()
        guard !name.isEmpty else {
            throw ProjectMutationError.invalidName("Project name cannot be empty.")
        }
        guard name != ".", name != "..",
              !name.hasPrefix("."),
              !name.contains("/"),
              !name.contains(":"),
              !name.contains("\\"),
              !name.contains("\n"),
              !name.contains("\r") else {
            throw ProjectMutationError.invalidName("Project name contains unsupported filesystem characters.")
        }
        guard name.caseInsensitiveCompare("General") != .orderedSame else {
            throw ProjectMutationError.reservedName
        }
        return name
    }

    static func canonicalProject(named value: String, in projectTitles: [String]) -> String? {
        let candidate = value.normalizedWhitespace()
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            .normalizedWhitespace()
        let matches = projectTitles.filter {
            $0.normalizedWhitespace().caseInsensitiveCompare(candidate) == .orderedSame
        }
        return matches.count == 1 ? matches[0] : nil
    }
}

nonisolated enum ProjectMutationCommand: Equatable, Sendable {
    case create(name: String)
    case rename(source: String, destination: String)
    case delete(source: String, reassignTo: String)
}

nonisolated enum ProjectMutationIntentResolution: Equatable, Sendable {
    case command(ProjectMutationCommand)
    case clarification(String)
    case none
}

nonisolated struct ProjectMutationIntentRouter: Sendable {
    func resolve(_ input: String, projectTitles: [String]) -> ProjectMutationIntentResolution {
        let prompt = input.normalizedWhitespace()
        guard !prompt.isEmpty else { return .none }

        if let captures = captures(
            pattern: #"^create\s+(?:a\s+)?(?:new\s+)?project\s+(?:called|named)\s+(.+)$"#,
            in: prompt
        ), let requestedName = captures.first {
            do {
                let name = try ProjectNameValidator.normalizedName(requestedName)
                if let existing = ProjectNameValidator.canonicalProject(named: name, in: projectTitles) {
                    return .clarification("A project named \(existing) already exists.")
                }
                return .command(.create(name: name))
            } catch {
                return .clarification(error.localizedDescription)
            }
        }

        if let captures = captures(pattern: #"^rename\s+(.+?)\s+to\s+(.+)$"#, in: prompt),
           captures.count == 2 {
            guard let source = canonicalProjectReference(captures[0], in: projectTitles) else {
                return .clarification("I couldn't find a unique project named \(cleaned(captures[0])).")
            }
            do {
                let destination = try ProjectNameValidator.normalizedName(captures[1])
                if source.caseInsensitiveCompare(destination) == .orderedSame {
                    return .clarification("Choose a different name for \(source).")
                }
                if let existing = ProjectNameValidator.canonicalProject(named: destination, in: projectTitles) {
                    return .clarification("A project named \(existing) already exists.")
                }
                return .command(.rename(source: source, destination: destination))
            } catch {
                return .clarification(error.localizedDescription)
            }
        }

        if prompt.range(of: #"^delete\s+"#, options: [.regularExpression, .caseInsensitive]) != nil {
            guard let captures = captures(
                pattern: #"^delete\s+(.+?)(?:,)?\s+(?:and\s+)?move\s+(?:all\s+)?(?:of\s+)?(?:its\s+)?tasks\s+to\s+(.+)$"#,
                in: prompt
            ), captures.count == 2 else {
                return .clarification("Deleting a project requires a task destination, for example: Delete Marketing, move its tasks to General.")
            }
            guard let source = canonicalProjectReference(captures[0], in: projectTitles) else {
                return .clarification("I couldn't find a unique project named \(cleaned(captures[0])).")
            }
            let destinationCandidate = cleaned(captures[1])
            let destination: String?
            if destinationCandidate.caseInsensitiveCompare("General") == .orderedSame {
                destination = "General"
            } else {
                destination = canonicalProjectReference(destinationCandidate, in: projectTitles)
            }
            guard let destination else {
                return .clarification("I couldn't find a unique destination project named \(destinationCandidate).")
            }
            guard source.caseInsensitiveCompare(destination) != .orderedSame else {
                return .clarification("Choose a different destination before deleting \(source).")
            }
            return .command(.delete(source: source, reassignTo: destination))
        }

        return .none
    }

    private func captures(pattern: String, in input: String) -> [String]? {
        let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        let range = NSRange(input.startIndex..<input.endIndex, in: input)
        guard let match = regex.firstMatch(in: input, range: range) else { return nil }
        return (1..<match.numberOfRanges).compactMap { index in
            guard let range = Range(match.range(at: index), in: input) else { return nil }
            return String(input[range]).normalizedWhitespace()
        }
    }

    private func cleaned(_ value: String) -> String {
        value.normalizedWhitespace()
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'.,"))
            .normalizedWhitespace()
    }

    private func canonicalProjectReference(_ value: String, in projectTitles: [String]) -> String? {
        if let direct = ProjectNameValidator.canonicalProject(named: value, in: projectTitles) {
            return direct
        }
        let normalized = cleaned(value)
        guard normalized.lowercased().hasPrefix("project ") else { return nil }
        return ProjectNameValidator.canonicalProject(
            named: String(normalized.dropFirst("project ".count)),
            in: projectTitles
        )
    }
}
