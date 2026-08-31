import Foundation

nonisolated struct MockModelProvider: NextModelProvider {
    let identity = ModelProviderIdentity(
        id: .mock,
        displayName: "Development Mock",
        modelName: "deterministic-heuristics",
        kind: .development
    )

    let capabilities = ModelCapabilities(
        streaming: .buffered,
        features: [.structuredOutput],
        contextWindowTokens: 32_000,
        maximumOutputTokens: 4_096
    )

    func availability() async -> ModelProviderAvailability { .available }

    func respond(to request: ModelRequest) async throws -> ModelResponse {
        try validate(request)
        let prompt = request.context.last(where: { $0.role == .user })?.text ?? ""
        switch request.output {
        case .text:
            return ModelResponse(
                text: "Strategic note: \(prompt.normalizedWhitespace())",
                structuredOutput: nil,
                toolCalls: [],
                stopReason: .completed,
                provider: identity,
                usage: .zero,
                continuationMetadata: [:]
            )
        case .structured:
            let title = TaskRequestTitleExtractor.title(from: prompt)
            return ModelResponse(
                text: nil,
                structuredOutput: .object([
                    "tasks": .array([
                        .object([
                            "title": .string(title),
                            "project": .null,
                            "date": .null,
                            "timeWindow": .null
                        ])
                    ])
                ]),
                toolCalls: [],
                stopReason: .completed,
                provider: identity,
                usage: .zero,
                continuationMetadata: [:]
            )
        }
    }

    private func validate(_ request: ModelRequest) throws {
        for requirement in request.requiredCapabilities where !capabilities.features.contains(requirement) {
            throw NextModelError.unsupportedCapability(requirement)
        }
    }
}
