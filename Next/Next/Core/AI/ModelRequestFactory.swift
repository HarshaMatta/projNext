import CryptoKit
import Foundation

nonisolated enum ModelRequestFactory {
    static func makeRequest(
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind,
        privacyBoundary: ModelPrivacyBoundary
    ) -> ModelRequest {
        let blocks = contextBlocks(messages: messages, context: context, kind: kind)
        let output: ModelOutputContract
        let tools: [ModelToolDefinition]
        let toolPolicy: ModelToolPolicy
        let requirements: Set<ModelCapability>

        switch kind {
        case .conversation:
            output = .text
            tools = []
            toolPolicy = .disabled
            requirements = []
        case .taskExtraction:
            output = .structured(name: "task_proposals", schema: taskProposalSchema)
            tools = []
            toolPolicy = .disabled
            requirements = [.structuredOutput]
        }

        return ModelRequest(
            deduplicationHash: requestHash(blocks: blocks, kind: kind),
            context: blocks,
            output: output,
            tools: tools,
            toolPolicy: toolPolicy,
            maximumOutputTokens: 1_024,
            requiredCapabilities: requirements,
            privacyBoundary: privacyBoundary
        )
    }

    static let taskProposalSchema: ModelJSONValue = .object([
        "type": .string("object"),
        "additionalProperties": .boolean(false),
        "properties": .object([
            "tasks": .object([
                "type": .string("array"),
                "minItems": .integer(1),
                "maxItems": .integer(100),
                "items": .object([
                    "type": .string("object"),
                    "additionalProperties": .boolean(false),
                    "properties": .object([
                        "title": .object(["type": .string("string"), "minLength": .integer(1)]),
                        "project": nullableStringSchema,
                        "date": .object([
                            "anyOf": .array([
                                .object(["type": .string("string"), "format": .string("date")]),
                                .object(["type": .string("null")])
                            ])
                        ]),
                        "timeWindow": nullableStringSchema
                    ]),
                    "required": .array(["title", "project", "date", "timeWindow"].map(ModelJSONValue.string))
                ])
            ])
        ]),
        "required": .array([.string("tasks")])
    ])

    private static let nullableStringSchema: ModelJSONValue = .object([
        "anyOf": .array([
            .object(["type": .string("string")]),
            .object(["type": .string("null")])
        ])
    ])

    private static func contextBlocks(
        messages: [ChatMessage],
        context: MarkdownTaskParser.CompactedContext,
        kind: AIRequestKind
    ) -> [ModelContextBlock] {
        var blocks = [
            ModelContextBlock(
                role: .system,
                text: PromptBuilder.systemPrompt(for: kind),
                cachePolicy: .ephemeralBreakpoint
            ),
            ModelContextBlock(
                role: .vaultContext,
                text: PromptBuilder.contextText(from: context),
                cachePolicy: .ephemeralBreakpoint
            )
        ]
        if messages.count > 10 {
            let olderSummary = messages.dropLast(10).suffix(20).map { message in
                let role = message.sender == .assistant ? "Assistant" : "User"
                return "\(role): \(String(message.text.prefix(240)))"
            }.joined(separator: "\n")
            blocks.append(ModelContextBlock(
                role: .assistant,
                text: "Deterministic summary of earlier conversation:\n\(olderSummary)",
                cachePolicy: .ephemeralBreakpoint
            ))
        }
        blocks.append(contentsOf: messages.suffix(10).map {
            ModelContextBlock(
                role: $0.sender == .assistant ? .assistant : .user,
                text: $0.text
            )
        })
        return blocks
    }

    private static func requestHash(blocks: [ModelContextBlock], kind: AIRequestKind) -> String {
        let source = ([kind.rawValue] + blocks.map { "\($0.role.rawValue):\($0.text)" })
            .joined(separator: "\u{1f}")
        return SHA256.hash(data: Data(source.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

nonisolated extension ModelJSONValue {
    var foundationObject: Any {
        switch self {
        case .object(let value): value.mapValues(\.foundationObject)
        case .array(let value): value.map(\.foundationObject)
        case .string(let value): value
        case .integer(let value): value
        case .number(let value): value
        case .boolean(let value): value
        case .null: NSNull()
        }
    }

    init(foundationObject value: Any) throws {
        switch value {
        case let value as [String: Any]:
            self = .object(try value.mapValues(ModelJSONValue.init(foundationObject:)))
        case let value as [Any]:
            self = .array(try value.map(ModelJSONValue.init(foundationObject:)))
        case let value as String:
            self = .string(value)
        case let value as NSNumber:
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                self = .boolean(value.boolValue)
            } else if value.doubleValue.rounded() == value.doubleValue {
                self = .integer(value.intValue)
            } else {
                self = .number(value.doubleValue)
            }
        case _ as NSNull:
            self = .null
        default:
            throw NextModelError.schemaValidationFailed(
                diagnostics: "Unsupported JSON value.",
                responseHash: nil
            )
        }
    }

    func decoded<T: Decodable>(as type: T.Type) throws -> T {
        let data = try JSONSerialization.data(withJSONObject: foundationObject, options: [.sortedKeys])
        return try JSONDecoder().decode(type, from: data)
    }
}
