import Foundation
import Testing
@testable import NextCore

@Test
func snapshotRoundTripsAndPersists() throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = WidgetSnapshotStore(fileURL: directory.appendingPathComponent("snapshot.json"))
    let snapshot = WidgetSnapshot.placeholder(now: Date(timeIntervalSince1970: 1_000))
    try store.write(snapshot)

    #expect(try store.read() == snapshot)
}

@Test
func scopedSnapshotRejectsSignedOutAndRetiredAccountGenerations() throws {
    let suite = "Next.Test.WidgetScope." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: file)
    }
    func bind(_ subject: UUID, generation: String) throws -> WidgetAccountScope {
        struct Binding: Encodable { let subject: UUID; let workspaceId: String }
        defaults.set(generation, forKey: "Next.activeAccountGeneration")
        defaults.set(try JSONEncoder().encode(Binding(subject: subject, workspaceId: "widget-account")),
                     forKey: "Next.authenticatedWorkspaceBinding.v1")
        return WidgetAccountScope(subject: subject, workspaceId: "widget-account", generation: generation)
    }
    let a = UUID()
    let scope = try bind(a, generation: "first-a")
    let snapshot = WidgetSnapshot.placeholder(now: Date(timeIntervalSince1970: 1_000))
    let writer = WidgetSnapshotStore(fileURL: file, accountDefaults: defaults)
    try writer.write(snapshot, scope: scope)
    // A restarted extension must resolve the account from shared state.
    #expect(try WidgetSnapshotStore(fileURL: file, accountDefaults: defaults).read() == snapshot)
    defaults.removeObject(forKey: "Next.authenticatedWorkspaceBinding.v1")
    #expect(try writer.read() == .empty, "Failed file cleanup must not expose a signed-out projection")
    _ = try bind(UUID(), generation: "b")
    #expect(try writer.read() == .empty)
    let newA = try bind(a, generation: "second-a")
    #expect(try writer.read() == .empty, "Returning to A must not revive the old generation")
    #expect(throws: WidgetSnapshotStoreError.staleAccountScope) { try writer.write(snapshot, scope: scope) }
    try writer.write(snapshot, scope: newA)
    #expect(try writer.read() == snapshot)
    // Emulate a separate process that validated before switching and replaced
    // the file afterward. The old envelope must never be relabeled as new A.
    try WidgetSnapshotStore(fileURL: file).write(snapshot, scope: scope)
    #expect(try WidgetSnapshotStore(fileURL: file, accountDefaults: defaults).read() == .empty)
}

@Test
func scopedSnapshotFailsClosedForLegacyMalformedAndUnavailableBinding() throws {
    let suite = "Next.Test.WidgetScope." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: file)
    }
    let snapshot = WidgetSnapshot.placeholder(now: Date(timeIntervalSince1970: 1_000))
    try WidgetSnapshotStore(fileURL: file).write(snapshot)
    let scoped = WidgetSnapshotStore(fileURL: file, accountDefaults: defaults)
    #expect(try scoped.read() == .empty)
    defaults.set("generation", forKey: "Next.activeAccountGeneration")
    defaults.set(Data("invalid binding".utf8), forKey: "Next.authenticatedWorkspaceBinding.v1")
    #expect(try scoped.read() == .empty)
    let binding = "{\"subject\":\"\(UUID().uuidString)\",\"workspaceId\":\"widget-account\"}"
    defaults.set(Data(binding.utf8), forKey: "Next.authenticatedWorkspaceBinding.v1")
    #expect(try scoped.read() == .empty, "Unscoped legacy snapshots are not authenticated")
    try Data("invalid snapshot".utf8).write(to: file)
    #expect(try scoped.read() == .empty)
    #expect(try WidgetSnapshotStore(fileURL: file, requiresAccountScope: true).read() == .empty)
    try scoped.write(.empty)
    #expect(try scoped.read() == .empty)
}

@Test
func builderUsesRealDatesAndDurationFractions() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = Date(timeIntervalSince1970: 1_785_196_800) // 2026-07-28 UTC
    let builder = WidgetSnapshotBuilder()
    let snapshot = builder.makeSnapshot(
        categories: [SnapshotCategorySource(id: "general", name: "Inbox", paletteIdentifier: "matcha")],
        tasks: [
            SnapshotTaskSource(
                id: "one",
                title: "One",
                categoryID: "general",
                scheduledDate: "2026-07-28",
                startMinute: 600,
                endMinute: 660,
                isComplete: false
            ),
            SnapshotTaskSource(
                id: "two",
                title: "Two",
                categoryID: "general",
                scheduledDate: "2026-07-28",
                startMinute: 660,
                endMinute: 780,
                isComplete: false
            )
        ],
        now: now,
        calendar: calendar
    )

    #expect(snapshot.todayTasks.count == 2)
    #expect(snapshot.scheduleBlocks.map(\.stripFraction) == [1.0 / 3.0, 2.0 / 3.0])
}

private actor RecordingLedger: TaskLedgerWriting {
    private(set) var lines: [String] = []

    func appendTaskLine(_ line: String, destination: TaskDestination) {
        lines.append(line)
    }
}

@Test
func taskWriterProducesCanonicalInboxLine() async throws {
    let ledger = RecordingLedger()
    let writer = TaskWriter(ledger: ledger, makeID: { "stable-id" })

    let created = try await writer.createTask(title: "  Draft\nrelease notes  ")

    #expect(created.markdownLine == "- [ ] Draft release notes [status: active] <!-- id: stable-id -->")
    #expect(await ledger.lines == [created.markdownLine])
}

@Test
func deepLinksRoundTrip() {
    let links: [WidgetDeepLink] = [
        .todoToday(categoryID: "general"),
        .schedule(date: "2026-07-28"),
        .capture,
        .ai
    ]

    for link in links {
        #expect(WidgetDeepLink(url: link.url) == link)
    }
}
