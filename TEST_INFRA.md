# TEST_INFRA.md

## Test Philosophy
Opaque-box, requirement-driven testing with custom stubs/mocks to simulate AppKit window behaviors, sandbox stale scenarios, trackpad movements, and metadata parsing lifecycle on the native macOS version of Next.

## Test Inventory (60 Test Cases)
The test suite resides in `NextTests/E2EUpgradesTests.swift`.

### 1. Sandbox Security & Automated Lifecycle Bookmarks (R1)
#### Tier 1: Feature Coverage
- `testSandboxRestoresFolderOnLaunch`: Checks restoring valid bookmark data in storage.
- `testSandboxReAuthTriggeredWhenStale`: Checks that alert/banner is triggered when resolved isStale is true.
- `testSandboxFlushesToDiskOnAppBackground`: Checks AppKit scene phase/background notification triggers instant save.
- `testSandboxFlushesToDiskOnWindowFocusLost`: Checks focus lost notification triggers instant save.
- `testBookmarkStorageSavesDataOnLink`: Checks linking updates storage and persists bookmark data.
#### Tier 2: Boundary & Corner Cases
- `testSandboxHandlesInvalidBookmarkDataGracefully`: Checks resolution failure handles corrupted data.
- `testSandboxHandlesStaleReAuthDismissal`: Checks re-auth flow when user cancels/dismisses AppKit alert.
- `testSandboxFlushesMultipleTimesRapidly`: Checks rapid consecutive focus losses don't corrupt files.
- `testSandboxRestoresWhenNoBookmarkStored`: Checks clean start behavior when defaults key is nil.
- `testSandboxRevokedPermissionAlertState`: Checks behavior when URL cannot start accessing security scoped resource.

### 2. Configurable 24-Hour Canvas & Expanded Horizontal Layout (R2)
#### Tier 1: Feature Coverage
- `testDailyTimelineGridFull24Hours`: Checks daily timeline grid layout engine works across 0..23 hours.
- `testMultiDayLayoutWorkWeek`: Checks Work Week layout engine initializes and reports correct number of days (5 days).
- `testMultiDayLayoutFullWeek`: Checks Full Week layout engine initializes and reports correct number of days (7 days).
- `testTimelineDropSnappingAcross24Hours`: Checks snapping calculation is correct in late hours (e.g. 23:45).
- `testTimelineLayoutScaleAdjustsToLargeDisplay`: Checks visible grid scaling or width factor adjust calculations.
#### Tier 2: Boundary & Corner Cases
- `test24HourTimelineGridClampingOutOfBounds`: Checks clamping of drops outside 0-24 range.
- `testEmptyTimelineGridMultiDayRendering`: Checks engine behaves when no blocks are scheduled in a 5-day / 7-day span.
- `testTimelineOverlappingBlocksAtMidnight`: Checks clustering/overlap layout logic for blocks bridging/colliding around 23:59 and 00:00.
- `testMultiDayLayoutWithCustomVisibleHours`: Checks custom visible hours set.
- `testExtremelyNarrowDisplayTimelineScaling`: Checks scale factors with near-zero screen widths to ensure no division-by-zero crashes.

### 3. Rich Accordion Swipe & Trackpad Reordering Controls (R3)
#### Tier 1: Feature Coverage
- `testSwipeActionsExistInTodoRow`: Checks swipe actions presence or interaction state configuration.
- `testTrackpadReorderingCursorDragStarts`: Checks drag-and-drop session initialization on todo list view or rows.
- `testTrackpadReorderingPositionTracking`: Checks reordering positions track coordinate shift during cursor movement.
- `testTodoViewSwipeGesturesTriggerCustomActions`: Checks swipe triggers complete/delete action closures.
- `testReorderContainerNativeSetup`: Checks custom layouts/stacks contain the reordering container configuration.
#### Tier 2: Boundary & Corner Cases
- `testSwipeActionOnEmptyTodoGroup`: Checks swipe gesture on an empty category doesn't crash or trigger incorrect item indexes.
- `testRapidSuccessiveSwipeTriggers`: Checks rapid swipe inputs behavior.
- `testTrackpadDragOutOfContainerBounds`: Checks dragging a row completely outside the TodoView scroll frame doesn't crash and handles drop cancellation.
- `testTrackpadReorderingSingleItemNoOp`: Checks reordering when the list has exactly 1 item.
- `testTrackpadDragAndDropInvalidOffsets`: Checks handling invalid offsets.

### 4. Extended Metadata & Automated Data Pruning (R4)
#### Tier 1: Feature Coverage
- `testPriorityMarkerParsing`: Checks `[priority: high]` parsed into priority property.
- `testEffortEstimationParsing`: Checks `[effort: 45m]` parsed into effort property.
- `testDeepWorkClassificationParsing`: Checks `[tag: deepwork]` parsed into tags list.
- `testBackgroundWorkerCompletedTaskPruning`: Checks background worker identifies completed tasks older than 30 days.
- `testPrunedTasksAppendedToArchiveFile`: Checks completed tasks >30 days are appended to matching `.archive.md` file.
#### Tier 2: Boundary & Corner Cases
- `testMalformedMetadataParsing`: Checks malformed priority/effort tags don't crash and are parsed gracefully.
- `testPruningTaskWithExactly30DaysAge`: Checks boundary case where age is exactly 30 days.
- `testArchiveFileCreationWhenNotExisting`: Checks background worker creates the archive file if it doesn't already exist.
- `testMetadataParsingCaseInsensitivity`: Checks case variation in tags, e.g. `[Priority: High]`, `[EFFORT: 2H]`.
- `testPruningHandlesEmptyCompletedTasksList`: Checks background worker runs on zero completed tasks without doing anything.

### 5. AppKit Keyboard Controls & Desktop Affordances (R5)
#### Tier 1: Feature Coverage
- `testGlobalCmdNShortcutTriggersCreation`: Checks Cmd+N triggers new item creation.
- `testGlobalCmdTShortcutTriggersToday`: Checks Cmd+T navigation to today.
- `testGlobalCmd1_3ShortcutsSwitchFocusZones`: Checks switching focus zones.
- `testDesktopAffordancesShowFocusIndicatorRings`: Checks view focus indicator states.
- `testHoverAndTooltipsConfigured`: Checks hover state properties and tooltip values.
#### Tier 2: Boundary & Corner Cases
- `testKeyboardShortcutRapidConsecutiveTriggers`: Checks rapid Cmd+N creates multiple tasks without race conditions.
- `testKeyboardShortcutActivePaneFocusLimits`: Checks bounds for Cmd+1-3 switching.
- `testDesktopFocusRingsWhenAppLosesActiveFocus`: Checks focus rings visibility/appearance when window loses key status.
- `testHoverStatesResetWhenCursorLeavesAppWindow`: Checks hover properties update when pointer leaves bounds.
- `testKeyboardShortcutWhenModalAlertPresented`: Checks shortcuts (like Cmd+N) are ignored when a sheet or AppKit alert is active.

### 6. Cross-Feature Combinations (Tier 3 - 5 tests)
- `testArchivingCompletedTaskRemovesItFromTimeline`: Checks completed task pruning updates timeline view.
- `testSandboxFolderReAuthClearsOrRestoresCanvas`: Checks alert triggers canvas updates.
- `testKeyboardShortcutCmdNUpdatesTodoAndStagingRibbon`: Checks Cmd+N updates both panels.
- `testReorderingTimelineBlockUpdatesMetadataLineAge`: Checks dragging item updates age.
- `testSwipeCompleteTaskTriggersDataPruningCheck`: Checks swipe completion starts background task pruning.

### 7. Real-World Application Scenarios (Tier 4 - 5 tests)
- `testRealWorldFullWeekPlanningWorkflow`: Simulates opening app, switching to 7-day view, adding high-priority task, and scheduling it.
- `testRealWorldDataCleanupAndArchivingWorkflow`: Simulates background task archiving tasks older than 30 days on launch.
- `testRealWorldRapidDesktopControlWorkflow`: Simulates power user navigating via shortcuts, checking focus states and hover states.
- `testRealWorldTrackpadBasedScheduleAdjustment`: Simulates trackpad drag-and-drop snapping and popup duration resize.
- `testRealWorldWorkspaceSandboxInterruption`: Simulates app loss of focus trigger file flushes and alert triggers during stale bookmark resolution.
