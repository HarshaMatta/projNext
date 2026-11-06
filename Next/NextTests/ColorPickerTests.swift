import XCTest
@testable import Next

@MainActor
final class ColorPickerTests: XCTestCase {
    private var tempDir: URL!
    
    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = try makeTemporaryDirectory()
    }
    
    override func tearDownWithError() throws {
        tempDir = nil
        try super.tearDownWithError()
    }
    
    private func waitForColor(_ color: String, at noteURL: URL) async {
        let expected = "color: \"\(color)\""
        let written = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let contents = try? String(contentsOf: noteURL, encoding: .utf8) else { return false }
            return contents.contains(expected)
        }, object: nil)
        await fulfillment(of: [written], timeout: 10)
    }

    func testUISelectionWritesFrontmatter() async throws {
        let projectsDir = tempDir.appendingPathComponent("01_Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        
        let noteURL = projectsDir.appendingPathComponent("Design.md")
        let initialNoteContent = """
        ---
        title: "Design"
        color: "matcha"
        ---
        
        ## Tasks
        - [ ] Task A
        """
        try initialNoteContent.write(to: noteURL, atomically: true, encoding: .utf8)
        
        let worker = FakeVaultWorker(tasks: [], generalTasksURL: tempDir.appendingPathComponent("General.tasks.md"))
        let store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: SpyRolloverScheduler()
        )
        store.applyLinkedVault(rootURL: tempDir)
        
        let mutationService = TaskMutationService(state: store, worker: worker)
        
        mutationService.updateProjectColor(for: "Design", to: .terracotta)
        
        await waitForColor("terracotta", at: noteURL)
        
        let updatedContents = try String(contentsOf: noteURL, encoding: .utf8)
        
        XCTAssertTrue(updatedContents.contains("color: \"terracotta\""))
        XCTAssertFalse(updatedContents.contains("color: \"matcha\""))
        XCTAssertTrue(updatedContents.contains("title: \"Design\""))
        XCTAssertTrue(updatedContents.contains("- [ ] Task A"))
    }
    
    func testMissingFileFallbackGeneration() async throws {
        let worker = FakeVaultWorker(tasks: [], generalTasksURL: tempDir.appendingPathComponent("General.tasks.md"))
        let store = WorkspaceStore(
            worker: worker,
            rolloverScheduler: SpyRolloverScheduler()
        )
        store.applyLinkedVault(rootURL: tempDir)
        
        let mutationService = TaskMutationService(state: store, worker: worker)
        
        let noteURL = tempDir
            .appendingPathComponent("01_Projects", isDirectory: true)
            .appendingPathComponent("Marketing.md")
            
        XCTAssertFalse(FileManager.default.fileExists(atPath: noteURL.path))
        
        mutationService.updateProjectColor(for: "Marketing", to: .warmSand)
        
        await waitForColor("warmSand", at: noteURL)
        
        XCTAssertTrue(FileManager.default.fileExists(atPath: noteURL.path))
        let contents = try String(contentsOf: noteURL, encoding: .utf8)
        
        XCTAssertTrue(contents.contains("title: \"Marketing\""))
        XCTAssertTrue(contents.contains("color: \"warmSand\""))
        XCTAssertTrue(contents.contains("---"))
    }
}
