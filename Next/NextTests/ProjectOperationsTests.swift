import XCTest
@testable import Next

final class ProjectOperationsTests: XCTestCase {
    private let router = ProjectMutationIntentRouter()

    func testCreateProjectIsDeterministic() {
        XCTAssertEqual(
            router.resolve("Create a new project called Product Launch", projectTitles: ["Work"]),
            .command(.create(name: "Product Launch"))
        )
    }

    func testRenameUsesCanonicalExistingName() {
        XCTAssertEqual(
            router.resolve("rename product   launch to Release", projectTitles: ["Product Launch"]),
            .command(.rename(source: "Product Launch", destination: "Release"))
        )
        XCTAssertEqual(
            router.resolve("rename project Product Launch to Release", projectTitles: ["Product Launch"]),
            .command(.rename(source: "Product Launch", destination: "Release"))
        )
    }

    func testDeleteRequiresExplicitReassignment() {
        guard case let .clarification(message) = router.resolve(
            "delete Product Launch",
            projectTitles: ["Product Launch"]
        ) else { return XCTFail("Expected clarification") }
        XCTAssertTrue(message.contains("requires a task destination"))
    }

    func testDeleteToGeneralUsesCanonicalSource() {
        XCTAssertEqual(
            router.resolve(
                "Delete product launch, move all of its tasks to General",
                projectTitles: ["Product Launch"]
            ),
            .command(.delete(source: "Product Launch", reassignTo: "General"))
        )
    }

    func testReservedAndFilesystemUnsafeNamesAreRejected() {
        XCTAssertThrowsError(try ProjectNameValidator.normalizedName("General"))
        XCTAssertThrowsError(try ProjectNameValidator.normalizedName("Roadmap/2027"))
        XCTAssertThrowsError(try ProjectNameValidator.normalizedName(".."))
    }

    func testProjectProposalFieldsPersist() throws {
        let proposal = AITaskProposal(items: [
            AITaskProposalItem(
                displayText: "Rename Product to Release",
                proposedTaskLine: "",
                preferredProjectTitle: nil,
                operation: .renameProject,
                sourceProjectTitle: "Product",
                destinationProjectTitle: "Release"
            )
        ])

        let decoded = try JSONDecoder().decode(
            AITaskProposal.self,
            from: JSONEncoder().encode(proposal)
        )

        XCTAssertEqual(decoded, proposal)
        XCTAssertEqual(decoded.items.first?.sourceProjectTitle, "Product")
        XCTAssertEqual(decoded.items.first?.destinationProjectTitle, "Release")
    }
}
