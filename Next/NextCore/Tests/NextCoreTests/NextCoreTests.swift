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
