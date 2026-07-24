import Foundation
import FoundationModels

@Generable(description: "A normalized task proposal extracted from the user's request.")
nonisolated struct AppleGeneratedTask {
    @Guide(description: "A short, clean action title without markdown or scheduling metadata.")
    var title: String

    @Guide(description: "The resolved calendar date in YYYY-MM-DD format, or nil when no date was requested.")
    var date: String?

    @Guide(description: "The 24-hour time range in HH:mm-HH:mm format, or nil when no time was requested.")
    var time: String?

    @Guide(description: "The requested workspace project name, or General when no project was specified.")
    var project: String?

    @Guide(description: "scheduled only when both date and time are present; otherwise active.")
    var status: String?
}

nonisolated final class AppleIntelligenceProvider: AIProviding {
    enum ProviderError: Error, Equatable, LocalizedError, Sendable {
        case unavailable
        case missingUserMessage

        var errorDescription: String? {
            switch self {
            case .unavailable:
                "Apple Intelligence is not currently available on this device."
            case .missingUserMessage:
                "No user message was provided."
            }
        }
    }

    private let model: SystemLanguageModel
    private let intentRouter: IntentRouter

    init(
        model: SystemLanguageModel = .default,
        intentRouter: IntentRouter = IntentRouter()
    ) {
        self.model = model
        self.intentRouter = intentRouter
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
        context: MarkdownTaskParser.CompactedContext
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
            instructions: PromptBuilder.staticSystemPrompt
        )
        let prompt = modelPrompt(messages: messages, context: context)

        switch intentRouter.responseIntent(for: userPrompt) {
        case .taskExtraction:
            let response = try await session.respond(
                to: taskExtractionPrompt(userPrompt: userPrompt, basePrompt: prompt),
                generating: AppleGeneratedTask.self
            )
            let generated = response.content
            return StructuredTaskProposalBuilder.proposal(
                from: StructuredTaskPayload(
                    title: generated.title,
                    date: generated.date,
                    time: generated.time,
                    project: generated.project,
                    status: generated.status
                ),
                originalPrompt: userPrompt
            )
        case .conversation:
            let response = try await session.respond(to: prompt)
            return .commentary(response.content)
        }
    }

    private func modelPrompt(
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext
    ) -> String {
        """
        Workspace context:
        \(PromptBuilder.contextText(from: context))

        Recent conversation:
        \(PromptBuilder.recentConversationText(from: messages))
        """
    }

    private func taskExtractionPrompt(
        userPrompt: String,
        basePrompt: String
    ) -> String {
        """
        \(basePrompt)

        Extract one task from the latest user request.
        Resolve relative dates against \(Self.todayString).
        Use 24-hour time only when the user specifies a time.
        Use status scheduled only when both date and time are present; otherwise use active.
        Default the project to General.
        Do not invent missing scheduling details.

        Latest user request:
        \(userPrompt)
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
