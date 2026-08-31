import Foundation
import FoundationModels

@available(iOS 26.0, macOS 26.0, *)
@Generable(description: "A batch of normalized task proposals extracted from the user's request.")
nonisolated struct AppleGeneratedTaskBatch {
    @Guide(description: "The normalized tasks extracted from the user's request.")
    var tasks: [AppleGeneratedTask]
}

@available(iOS 26.0, macOS 26.0, *)
@Generable(description: "A normalized task proposal extracted from the user's request.")
nonisolated struct AppleGeneratedTask {
    @Guide(description: "A short, clean action title without markdown or scheduling metadata.")
    var title: String

    @Guide(description: "The requested workspace project name, or nil when no project was specified.")
    var project: String?

    @Guide(description: "The resolved calendar date in YYYY-MM-DD format, or nil when no date was requested.")
    var date: String?

    @Guide(description: "The 24-hour time range in HH:mm-HH:mm format, or nil when no time was requested.")
    var timeWindow: String?
}

@available(iOS 26.0, macOS 26.0, *)
nonisolated final class AppleIntelligenceProvider: AIProviding {
    enum ProviderError: Error, Equatable, LocalizedError, Sendable {
        case unavailable
        case missingUserMessage
        case emptyTaskBatch

        var errorDescription: String? {
            switch self {
            case .unavailable:
                "Apple Intelligence is not currently available on this device."
            case .missingUserMessage:
                "No user message was provided."
            case .emptyTaskBatch:
                "No task was generated from the request."
            }
        }
    }

    private let model: SystemLanguageModel
    init(
        model: SystemLanguageModel = .default
    ) {
        self.model = model
    }

    static func isEligible(
        availability: SystemLanguageModel.Availability
    ) -> Bool {
        if case .available = availability {
            return true
        }
        return false
    }

    func generateResponse(
        for messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) async throws -> AIProviderResponse {
        guard Self.isEligible(availability: model.availability) else {
            throw ProviderError.unavailable
        }
        guard
            let userPrompt = messages.last(where: { $0.sender == .user })?.text,
            !userPrompt.normalizedWhitespace().isEmpty
        else {
            throw ProviderError.missingUserMessage
        }

        let session = LanguageModelSession(
            model: model,
            instructions: PromptBuilder.systemPrompt(for: kind)
        )
        let prompt = Self.modelPrompt(messages: messages, context: context)

        switch kind {
        case .taskExtraction:
            let response = try await session.respond(
                to: Self.taskExtractionPrompt(basePrompt: prompt),
                generating: AppleGeneratedTaskBatch.self
            )
            guard !response.content.tasks.isEmpty else {
                throw ProviderError.emptyTaskBatch
            }
            return StructuredTaskProposalBuilder.proposal(from: response.content, originalPrompt: userPrompt)
        case .conversation:
            let response = try await session.respond(to: prompt)
            return .commentary(response.content)
        }
    }

    static func modelPrompt(
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) -> String {
        """
        Vault context:
        \(PromptBuilder.contextText(from: context))

        Recent conversation:
        \(PromptBuilder.recentConversationText(from: messages))
        """
    }

    static func taskExtractionPrompt(basePrompt: String) -> String {
        """
        \(basePrompt)

        Extract the tasks from the latest user request.
        Resolve relative dates against \(Self.todayString).
        Use 24-hour time only when the user specifies a time.
        Leave the project nil when no project was specified.
        Do not invent missing scheduling details.
        """
    }

    private static var todayString: String {
        Date.now.formatted(
            .iso8601
                .year()
                .month()
                .day()
                .dateSeparator(.dash)
        )
    }
}
