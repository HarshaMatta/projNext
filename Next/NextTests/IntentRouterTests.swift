import XCTest
@testable import Next

final class IntentRouterTests: XCTestCase {
    private let router = IntentRouter()

    func testExactUnambiguousCompletionCommandResolves() {
        let intent = router.resolve(
            "mark File taxes done",
            knownTaskTitles: ["File taxes", "Review budget"]
        )

        XCTAssertEqual(intent, .markComplete(taskTitle: "File taxes"))
    }

    func testRelativeAndJudgmentLanguageReturnsNone() {
        let knownTaskTitles = ["File taxes", "Review budget"]
        let prompts = [
            "should I mark File taxes done",
            "help me complete File taxes",
            "why complete File taxes",
            "complete File taxes before Review budget",
            "mark File taxes done after Review budget",
            "is File taxes more important than Review budget",
            "prioritize File taxes"
        ]

        for prompt in prompts {
            XCTAssertEqual(
                router.resolve(prompt, knownTaskTitles: knownTaskTitles),
                .none,
                "Expected relative or judgment-bearing input to route to the model: \(prompt)"
            )
        }
    }

    func testAmbiguousDuplicatePartialAndUnknownTitlesReturnNone() {
        XCTAssertEqual(
            router.resolve("mark File taxes done", knownTaskTitles: ["File taxes", "File taxes"]),
            .none
        )
        XCTAssertEqual(
            router.resolve("mark File done", knownTaskTitles: ["File taxes"]),
            .none
        )
        XCTAssertEqual(
            router.resolve("complete Unknown task", knownTaskTitles: ["File taxes"]),
            .none
        )
        XCTAssertEqual(
            router.resolve("finish File taxes", knownTaskTitles: ["File taxes"]),
            .none
        )
    }
}
