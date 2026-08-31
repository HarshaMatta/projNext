import XCTest
@testable import Next

final class IntentRouterTests: XCTestCase {
    private let router = IntentRouter()

    func testExactUnambiguousCompletionCommandResolves() {
        let intent = router.resolve(
            "mark File taxes done",
            knownTaskTitles: ["File taxes", "Review budget"]
        )

        XCTAssertEqual(intent, .setCompletion(taskTitle: "File taxes", isCompleted: true))
    }

    func testExactReopenCommandsResolveWithoutProviderIntent() {
        let knownTitles = ["Send collaborator update"]
        XCTAssertEqual(
            router.resolve("reopen Send collaborator update", knownTaskTitles: knownTitles),
            .setCompletion(taskTitle: "Send collaborator update", isCompleted: false)
        )
        XCTAssertEqual(
            router.resolve("uncomplete send collaborator update", knownTaskTitles: knownTitles),
            .setCompletion(taskTitle: "Send collaborator update", isCompleted: false)
        )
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

    func testResponseIntentRoutesExplicitTaskRequestsToExtraction() {
        let prompts = [
            "Buy milk",
            "Add buy milk to my tasks",
            "Can you schedule the dentist tomorrow?",
            "Remind me to file taxes"
        ]

        for prompt in prompts {
            XCTAssertEqual(
                router.responseIntent(for: prompt),
                .taskExtraction,
                "Expected task extraction for: \(prompt)"
            )
        }
    }

    func testResponseIntentRoutesConversationWithoutTaskCuesToCommentary() {
        let prompts = [
            "",
            "Hello",
            "Why is this task overdue?",
            "Should I prioritize File taxes?",
            "Explain my schedule"
        ]

        for prompt in prompts {
            XCTAssertEqual(
                router.responseIntent(for: prompt),
                .conversation,
                "Expected conversation for: \(prompt)"
            )
        }
    }

    func testResponseIntentRoutesWeekPlanningToBatchSchedule() {
        let prompts = [
            "Plan my week",
            "Batch schedule my tasks",
            "Auto schedule my backlog",
            "Organize my week",
            "can you schedule all the unscheduled activities in workspace",
            "schedule everything",
            "reschedule the backlog",
            "plan all unscheduled tasks"
        ]

        for prompt in prompts {
            XCTAssertEqual(
                router.responseIntent(for: prompt),
                .batchSchedule,
                "Expected batchSchedule intent for: \(prompt)"
            )
        }
    }

    func testResponseIntentDoesNotTreatSingleOrConversationalRequestsAsBatchSchedule() {
        XCTAssertEqual(router.responseIntent(for: "Schedule the dentist tomorrow"), .taskExtraction)
        XCTAssertEqual(router.responseIntent(for: "Can you explain my backlog?"), .conversation)
        XCTAssertEqual(router.responseIntent(for: "Schedule an all-day meeting"), .taskExtraction)
    }

    func testResponseIntentRoutesScopedBatchCompletionAndReopen() {
        XCTAssertEqual(router.responseIntent(for: "Complete all tasks in Workspace"), .batchComplete)
        XCTAssertEqual(router.responseIntent(for: "Finish the two backlog items"), .batchComplete)
        XCTAssertEqual(router.responseIntent(for: "Reopen everything in Archive"), .batchReopen)
        XCTAssertEqual(router.responseIntent(for: "Uncomplete 3 tasks in Work"), .batchReopen)
        XCTAssertEqual(router.responseIntent(for: "Mark two tasks not done"), .batchReopen)
    }

    func testResponseIntentRoutesExplicitVaultQuestionsLocally() {
        let prompts = [
            "What's on my schedule?",
            "What is on the schedule today?",
            "What do I have to do today?",
            "What do I have on my schedule?",
            "What tasks do I have?",
            "What tasks are due today?",
            "Do I have any tasks due today?",
            "Show my tasks for today"
        ]

        for prompt in prompts {
            XCTAssertEqual(
                router.responseIntent(for: prompt),
                .queryVault,
                "Expected vault query for: \(prompt)"
            )
        }
    }

    func testResponseIntentKeepsAmbiguousHypotheticalAndCompoundQueriesOutOfVaultFastPath() {
        XCTAssertEqual(router.responseIntent(for: "What should I do?"), .conversation)
        XCTAssertEqual(
            router.responseIntent(for: "What would happen if I didn't do my tasks today?"),
            .conversation
        )
        XCTAssertEqual(
            router.responseIntent(for: "What's on my schedule, and can you also add a dentist appointment?"),
            .taskExtraction
        )
        XCTAssertEqual(router.responseIntent(for: "Explain my schedule?"), .conversation)
    }
}
