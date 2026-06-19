# App Summary

`Next` is a local-first SwiftUI workspace app built around a markdown vault. The app does not use a database as its source of truth. Instead, it links to a user-selected folder, parses task lines from markdown files, derives UI state from those files, and writes changes back in a conflict-aware way.

What the app does:
- Links a local or iCloud-backed workspace folder through a security-scoped bookmark.
- Parses markdown checkbox tasks from `General.tasks.md` and project task files.
- Groups tasks by project for a to-do view.
- Projects scheduled tasks into a calendar-like timeline.
- Lets the user create, edit, move, complete, delete, and schedule tasks.
- Provides a local AI chat workspace that can return commentary or task proposals.
- Lets the user set per-project accent colors from note frontmatter.
- Lets the user change global appearance mode.

Primary user workflows:
- First launch: link a workspace folder.
- Restore launch: reopen the previously bookmarked vault automatically.
- Daily task management: add, edit, complete, move, or delete tasks in the to-do tab.
- Planning: drag tasks onto the schedule grid, resize them, or edit scheduled items in a sheet.
- AI-assisted workflow: chat, receive commentary or task proposals, and approve proposals into the vault.
- Presentation: switch between system/light/dark appearance.

Core features:
- Vault-backed task parsing and mutation.
- Project grouping and color tagging from markdown frontmatter.
- Conflict-safe file writes with optimistic UI updates and rollback.
- Schedule timeline with drag/drop and time-window editing.
- Local persistence for appearance, vault bookmark, and AI conversations.
- iOS-first SwiftUI UI with compile-safe macOS/visionOS fallbacks.

Main technologies used:
- SwiftUI for the UI layer.
- Foundation for file I/O, dates, JSON, and regular expressions.
- Combine for observable stores.
- Concurrency and actors for background vault work.
- `NSFileCoordinator` and security-scoped bookmarks for safe folder access.
- `UserDefaults` for lightweight persistence.
- `CryptoKit` for SHA-256 line hashes.
- Conditional UIKit/AppKit integration for gestures, pasteboard, and haptics.

# Project Structure

```text
.
├── APP_OVERVIEW.md
├── developer_report.md
├── implementation_plan.md
├── walkthrough.md
└── Next/
    ├── Next.xcodeproj/              # Xcode project and schemes
    ├── Next/                        # App source target
    │   ├── App/                     # Root app shell
    │   ├── Assets.xcassets/         # Theme colors and app icon
    │   ├── Core/                    # Stores, services, parsing, vault IO, shared logic
    │   │   ├── AI/
    │   │   ├── Appearance/
    │   │   ├── Contracts/
    │   │   ├── Extensions/
    │   │   ├── Vault/
    │   │   └── Workspace/
    │   ├── DesignSystem/Theme/      # Shared colors, fonts, surface styling
    │   ├── Features/
    │   │   ├── AI/
    │   │   ├── Onboarding/
    │   │   ├── Schedule/
    │   │   ├── Todo/
    │   │   └── Workspace/
    │   └── Shared/Components/       # Reusable UI primitives
    └── NextTests/                   # Unit tests for parser, vault, projections, UI behavior
```

Major folder notes:
- `App/` contains the real root view and startup flow.
- `Core/` contains the app state stores, vault IO pipeline, mutation logic, and cross-feature contracts.
- `DesignSystem/Theme/` defines the paper-like visual language and shared font helpers.
- `Features/` contains screen-level SwiftUI views grouped by user-facing workflow.
- `Shared/Components/` contains reusable UI pieces used across multiple features.
- `NextTests/` protects the parsing, projection, write-conflict, layout, and state-update behavior.

# Architecture

Architectural pattern:
- This is best described as a SwiftUI-first, service-driven, MVVM-like app.
- The views are thin and mostly render derived state from observable stores.
- The stores own app-level state and coordinate services.
- Mutation and file I/O live outside the views in dedicated services and actors.
- The code is not database-centric. It is file-centric.

State management approach:
- `NextApp` creates a single `AppearanceController` and injects it into the environment.
- `AppRootView` owns `WorkspaceStore` and `AIWorkspaceStore` as `@StateObject`s.
- Feature screens receive those stores via `@ObservedObject`.
- View-local interaction state lives in `@State`, `@Binding`, and `@FocusState`.
- Async persistence work is wrapped in `Task {}` blocks and background actors.
- `WorkspaceStore` publishes derived task groups, schedule blocks, staging groups, banners, and initialization state.
- `AIWorkspaceStore` publishes conversations, selection state, and the active response state.

Data flow:
1. The user links a folder or restores a bookmarked vault.
2. `BookmarkStorageService` resolves the bookmark and grants security-scoped access.
3. `BackgroundVaultWorker` ensures the vault structure exists, scans markdown files, and parses tasks.
4. `MarkdownTaskParser` converts each line into a `TaskItem`.
5. `WorkspaceProjectionBuilder` derives project groups, schedule blocks, and staging groups.
6. `WorkspaceStore` publishes those projections to the UI.
7. User actions in the views call `WorkspaceStore` methods.
8. `WorkspaceStore` forwards those actions to `TaskMutationService`.
9. `TaskMutationService` applies optimistic UI updates immediately.
10. `BackgroundVaultWorker` and `VaultWriter` persist the change safely.
11. Success reloads the vault and prunes the optimistic transaction stack.
12. Conflicts or write failures trigger rollback and a transient banner.

Dependency relationships:
- Views depend on stores, not on file services directly.
- `WorkspaceStore` depends on protocols for parsing, writing, rollover scheduling, and bookmark storage.
- `TaskMutationService` depends on `WorkspaceStateApplying`, `MarkdownTaskParsing`, and `VaultWorkering`.
- `BackgroundVaultWorker` depends on `VaultWriter`, `MarkdownTaskParser`, bookmark resolution, file coordination, and security scope management.
- `VaultWriter` depends on `MarkdownFileSystemEngine`.
- `AIWorkspaceStore` depends on an `AIProviding` implementation and `AIConversationStore`.
- `AIWorkspaceStore` routes all task-file writes back through `WorkspaceStore` via `AIWorkspaceRouting`.
- `ProjectAccentCatalog` is shared global state for project palette lookup.

# Main Screens

## Onboarding

Purpose:
- Introduces the app and asks the user to link a local workspace folder.

Related Swift files:
- `Next/Next/Features/Onboarding/OnboardingView.swift`
- `Next/Next/App/AppRootView.swift`
- `Next/Next/Core/Workspace/BookmarkStorageService.swift`

Navigation destinations:
- Imports a folder using the system file picker.
- After a successful link, the app transitions into the workspace tab container.

Data sources:
- `WorkspaceStore.isInitialized`
- Vault bookmark stored in `UserDefaults`

## Workspace Shell

Purpose:
- Hosts the main three-tab workspace after the vault is initialized.

Related Swift files:
- `Next/Next/Features/Workspace/WorkspaceTabContainerView.swift`
- `Next/Next/Features/Workspace/Components/FloatingPaperDock.swift`
- `Next/Next/Features/Workspace/Models/WorkspaceTab.swift`

Navigation destinations:
- To-do tab
- Schedule tab
- AI tab
- Schedule staging pool bottom sheet

Data sources:
- `WorkspaceStore`
- `AIWorkspaceStore`

## To-do

Purpose:
- Shows tasks grouped by project and supports task creation and inline editing.

Related Swift files:
- `Next/Next/Features/Todo/TodoView.swift`
- `Next/Next/Features/Todo/TaskRowView.swift`
- `Next/Next/Core/Workspace/ProjectAccentCatalog.swift`
- `Next/Next/Core/Workspace/WorkspaceProjectionBuilder.swift`

Navigation destinations:
- Task property editor sheet
- Project color editor sheet
- Appearance settings sheet

Data sources:
- `WorkspaceStore.projectTaskGroups`
- `WorkspaceStore.projectTitles`
- `ProjectAccentCatalog.shared`

## Schedule

Purpose:
- Displays scheduled tasks in a 24-hour timeline with drag, resize, and edit interactions.

Related Swift files:
- `Next/Next/Features/Schedule/ScheduleView.swift`
- `Next/Next/Features/Schedule/Components/ScheduleTimelineGrid.swift`
- `Next/Next/Features/Schedule/Components/ScheduleBlockView.swift`
- `Next/Next/Features/Schedule/Components/BottomSheet.swift`
- `Next/Next/Features/Schedule/Components/StagingPoolDrawer.swift`
- `Next/Next/Features/Schedule/Components/EditScheduleItemView.swift`
- `Next/Next/Features/Schedule/Models/TimelineLayoutEngine.swift`
- `Next/Next/Features/Schedule/Models/ScheduleModels.swift`

Navigation destinations:
- Staging pool bottom sheet
- Edit scheduled item sheet

Data sources:
- `WorkspaceStore.scheduledBlocksByDate`
- `WorkspaceStore.task(for:)`
- `WorkspaceStore.cachedStagingGroups`

## AI Chat

Purpose:
- Provides a chat interface for commentary and task proposal review.

Related Swift files:
- `Next/Next/Features/AI/AIWorkspaceView.swift`
- `Next/Next/Features/AI/Components/AIConversationListView.swift`
- `Next/Next/Features/AI/Components/AIConversationDetailView.swift`
- `Next/Next/Features/AI/Components/AIMessageComposer.swift`
- `Next/Next/Features/AI/Components/AIChatMessageBubble.swift`
- `Next/Next/Features/AI/Components/AIProposalCard.swift`
- `Next/Next/Features/AI/Components/AIConversationListRow.swift`
- `Next/Next/Features/AI/Components/AIConversationEmptyStateView.swift`
- `Next/Next/Features/AI/Components/AICommandCodeBlock.swift`
- `Next/Next/Features/AI/Components/AIWorkspaceSupport.swift`

Navigation destinations:
- Conversation detail view on compact layouts.
- A split list/detail experience on regular-width layouts.

Data sources:
- `AIWorkspaceStore.conversations`
- `AIWorkspaceStore.selectedConversationID`
- `AIWorkspaceStore.respondingConversationID`

## Appearance Settings

Purpose:
- Allows the user to choose system, light, or dark appearance.

Related Swift files:
- `Next/Next/Core/Appearance/AppearanceController.swift`
- `Next/Next/Shared/Components/AppearanceSettingsButton.swift`
- `Next/Next/Shared/Components/AppearanceSettingsView.swift`
- `Next/Next/NextApp.swift`

Navigation destinations:
- Global sheet presented from the app root.

Data sources:
- `AppearanceController.mode`

# Key Models

- `TaskItem` - the parsed representation of a single markdown checkbox task, including raw line text, source file metadata, scheduling tokens, status, and warnings.
- `ProjectTaskGroup` - a project section in the to-do view, containing a title and its tasks.
- `ProjectVaultRoute` - links a project title to its note file and task file, if present.
- `VaultSnapshot` - the root folder, general task file, and project routes discovered during vault scanning.
- `ScheduleBlock` - the scheduled timeline representation of a task.
- `TimeIntervalBlock` - parsed start/end time range with helpers for duration and formatting.
- `ProjectPalette` - project accent color choice derived from note frontmatter or edited by the user.
- `TaskLifecycleStatus` - active, scheduled, or completed.
- `TaskFormatWarning` - parser warnings for malformed date, time, or rolled metadata.
- `Conversation` - persisted AI chat thread with title, messages, and timestamp.
- `ChatMessage` - one message inside a conversation, optionally carrying a task proposal.
- `AITaskProposal` - a proposed markdown task line returned by the AI layer.
- `AIConversationEntry` - legacy persisted AI message format used for migration.
- `ScheduleDay` - one visible day column in the schedule UI.
- `StagingTaskGroup` - backlog or staged unscheduled task grouping in the schedule drawer.
- `BottomSheetDetent` - collapsed, expanded, or super-expanded sheet height state.
- `ScheduleSpan` - one-day, two-day, or three-day schedule column span.
- `WorkspaceProjection` - derived read model that feeds the UI.
- `TaskMutationRecord` - snapshot used to roll back optimistic task mutations.
- `ConflictSafeLineMutation` / `ConflictSafeLineDeletion` - write operations that validate expected line hash and file modification date before mutating a file.

# Key Services & Managers

- `WorkspaceStore` - the main app state store. Owns vault linkage, derived projections, task lookup, optimistic rollback, banners, and mutation entry points.
- `TaskMutationService` - translates UI actions into markdown line mutations and file writes. Applies optimistic state updates, persists changes, and rolls back on failure.
- `BackgroundVaultWorker` - actor that coordinates vault reads/writes, scans the folder structure, parses tasks, sanitizes files, applies rollover sweeps, and respects security-scoped bookmarks.
- `VaultWriter` - conflict-safe file writer that checks line hashes and modification dates before editing markdown text.
- `MarkdownTaskParser` - central regex-based parser for checkbox tasks and metadata tokens.
- `MarkdownFileSystemEngine` - low-level byte-preserving line replacement and append engine.
- `WorkspaceProjectionBuilder` - converts the parsed task list into project groups, schedule blocks, staging backlog, and staging groups.
- `BookmarkStorageService` - stores, restores, and activates the vault bookmark in `UserDefaults`.
- `UserDefaultsBookmarkResolver` - resolves the persisted bookmark for background worker access.
- `RolloverCoordinator` - rolls incomplete overdue tasks forward to the current day and updates the `rolled` token.
- `MidnightRolloverScheduler` - schedules the next rollover check at the next midnight boundary.
- `ProjectAccentCatalog` - in-memory palette catalog for project titles.
- `AppearanceController` - global appearance state and sheet presentation manager.
- `AIWorkspaceStore` - conversation state, AI request orchestration, proposal confirmation, and persistence handoff.
- `AIConversationStore` - local conversation persistence and migration inside `UserDefaults`.
- `WorkspaceTabContainerView` - tab-shell coordinator that owns the active tab and the schedule staging pool sheet state.

# Navigation Flow

Launch to workspace:
1. `NextApp` starts and injects `AppearanceController`.
2. `ContentView` renders `AppRootView`.
3. `AppRootView` attempts to restore the bookmarked vault on `.task`.
4. If a linked vault exists, the app shows the main workspace tabs.
5. If no vault is linked, the app shows onboarding.
6. The user selects a folder through the file importer.
7. `BookmarkStorageService` stores the bookmark and activates security-scoped access.
8. `BackgroundVaultWorker` ensures the vault structure exists and loads parsed task state.

Main workflows after launch:
- To-do workflow:
  - Add a task in the quick-add card.
  - Expand a project section and edit items inline.
  - Long-press a row to open the task editor sheet.
  - Change project color from the project color editor sheet.
  - Swipe a row to complete it on iOS.
- Schedule workflow:
  - Switch to the schedule tab.
  - Drag a task from the staging pool onto the timeline.
  - Drag or resize an existing scheduled block.
  - Double-tap a block to open the edit sheet.
  - Toggle the staging pool bottom sheet with the top-right button.
- AI workflow:
  - Open the AI tab.
  - Start or select a conversation.
  - Send a prompt.
  - Receive either a commentary reply or a task proposal.
  - Approve a proposal to inject a task line into the vault.

Other navigation:
- Appearance settings can be opened from the app shell and from multiple feature headers.

# Data Storage

UserDefaults usage:
- `Next.appearanceMode` - stores the selected appearance mode.
- `Next.vaultBookmarkData` - stores the security-scoped folder bookmark.
- `Next.aiConversations` - stores encoded AI conversations.
- `Next.aiConversationEntries` - legacy AI conversation storage migrated on load.

SwiftData/CoreData usage:
- None. There is no SwiftData or Core Data persistence layer in this codebase.

Local files:
- The workspace folder is the app's source of truth.
- `General.tasks.md` is the general task ledger.
- `01_Projects/[Project].tasks.md` stores project task lists.
- `01_Projects/[Project].md` stores project notes and frontmatter, including the `color` value used for project accents.
- File access is coordinated and conflict-safe.

API integrations:
- There is no live remote API integration in this repository.
- `AIProviding` is protocol-driven, but the default implementation is `MockAIProvider`, which returns local commentary or a local proposal object.
- The architecture is ready for a real AI backend, but no production network provider is present here.

# Important Files

- `Next/Next/NextApp.swift` - app entry point, appearance injection, and global settings sheet.
- `Next/Next/ContentView.swift` - minimal wrapper that launches the root view.
- `Next/Next/App/AppRootView.swift` - boot logic, onboarding vs workspace switch, file import, and banner overlay.
- `Next/Next/Core/Contracts/AppProtocols.swift` - protocol boundaries for vault access, mutation, AI routing, and infrastructure abstractions.
- `Next/Next/Core/WorkspaceStore.swift` - main observable workspace state and mutation entry point.
- `Next/Next/Core/Workspace/TaskMutationService.swift` - optimistic file mutation layer for task edits, schedule changes, deletions, and AI injections.
- `Next/Next/Core/Workspace/WorkspaceProjectionBuilder.swift` - derives task groups, schedule blocks, and staging groups from parsed tasks.
- `Next/Next/Core/Workspace/BookmarkStorageService.swift` - links and restores the user-selected workspace folder.
- `Next/Next/Core/Workspace/ProjectAccentCatalog.swift` - shared project color catalog used by task rows and schedule blocks.
- `Next/Next/Core/Workspace/OptimisticTaskTransactionStack.swift` - rollback stack for write failures and conflicts.
- `Next/Next/Core/AI/AIWorkspaceStore.swift` - conversation state and AI request orchestration.
- `Next/Next/Core/AI/AIConversationStore.swift` - `UserDefaults` persistence and migration for AI conversations.
- `Next/Next/Core/Appearance/AppearanceController.swift` - theme mode persistence and sheet control.
- `Next/Next/Core/Vault/BackgroundVaultWorker.swift` - actor that loads, sanitizes, and writes the vault through coordinated file access.
- `Next/Next/Core/Vault/VaultWriter.swift` - conflict-safe writer that validates hashes and modification dates.
- `Next/Next/Core/Vault/MarkdownFileSystemEngine.swift` - byte-preserving file mutation engine for line replacement and append operations.
- `Next/Next/Core/Vault/MarkdownTaskParser.swift` - parser for checkbox lines, status tokens, dates, time windows, and rolled metadata.
- `Next/Next/Core/Vault/ProjectFrontmatterParser.swift` - extracts project palette frontmatter from note files.
- `Next/Next/Core/Vault/RolloverCoordinator.swift` - advances overdue tasks to the current day.
- `Next/Next/Core/Vault/MidnightRolloverScheduler.swift` - schedules the next rollover sweep.
- `Next/Next/Core/Vault/VaultSupportModels.swift` - core markdown and AI data models used across the app.
- `Next/Next/Core/Vault/UserDefaultsBookmarkResolver.swift` - resolves the saved vault bookmark outside the UI flow.
- `Next/Next/Core/Extensions/String+TaskMetadata.swift` - string normalization, SHA-256 hashing, and task display helpers.
- `Next/Next/Core/Extensions/LayoutPerformanceHelpers.swift` - iOS-oriented drag and CALayer performance helpers with platform fallbacks.
- `Next/Next/DesignSystem/Theme/PaperTheme.swift` - shared colors, fonts, and surface styling.
- `Next/Next/Features/Workspace/WorkspaceTabContainerView.swift` - top-level workspace navigation and schedule bottom sheet host.
- `Next/Next/Features/Workspace/Models/WorkspaceTab.swift` - defines the three tabs and their icons/titles.
- `Next/Next/Features/Todo/TodoView.swift` - project accordion screen, quick-add card, and project color editor sheet.
- `Next/Next/Features/Todo/TaskRowView.swift` - inline task editing, completion, metadata badges, and the task property editor sheet.
- `Next/Next/Features/Schedule/ScheduleView.swift` - schedule screen shell, span picker, and bottom sheet toggle.
- `Next/Next/Features/Schedule/Components/ScheduleTimelineGrid.swift` - timeline canvas, drag/drop destination handling, and current-time indicator.
- `Next/Next/Features/Schedule/Components/ScheduleBlockView.swift` - draggable/resizable scheduled block UI.
- `Next/Next/Features/Schedule/Components/BottomSheet.swift` - reusable staging-pool sheet with detents.
- `Next/Next/Features/Schedule/Components/StagingPoolDrawer.swift` - source list for unscheduled tasks that can be dragged into the timeline.
- `Next/Next/Features/Schedule/Components/EditScheduleItemView.swift` - schedule item editor sheet that writes back through the shared mutation service.
- `Next/Next/Features/Schedule/Models/TimelineLayoutEngine.swift` - pure layout math for block placement and drop resolution.
- `Next/Next/Features/Schedule/Models/ScheduleModels.swift` - schedule-specific models and detent/span helpers.
- `Next/Next/Features/AI/AIWorkspaceView.swift` - split-view vs compact AI workspace coordinator.
- `Next/Next/Features/AI/Components/AIConversationDetailView.swift` - chat transcript, auto-scroll behavior, and proposal display.
- `Next/Next/Features/AI/Components/AIConversationListView.swift` - conversation list and composer entry point.
- `Next/Next/Features/AI/Components/AIMessageComposer.swift` - reusable chat composer with keyboard toolbar support.
- `Next/Next/Features/AI/Components/AIProposalCard.swift` - approval card that injects a proposed task into the vault.
- `Next/Next/Features/AI/Components/AIChatMessageBubble.swift` - rendered chat messages and copy-to-pasteboard behavior.
- `Next/Next/Shared/Components/WorkspaceScreenShell.swift` - common layout shell for major screens.
- `Next/Next/Shared/Components/WorkspaceHeader.swift` - shared title/detail header pattern.
- `Next/Next/Shared/Components/AppearanceSettingsView.swift` - global appearance selector sheet.
- `Next/Next/Shared/Components/AppearanceSettingsButton.swift` - open-settings control used across screens.
- `Next/Next/Shared/Components/PaperIconButton.swift` - standard circular icon button primitive.
- `Next/Next/Shared/Components/TransientBannerView.swift` - ephemeral error/conflict banner.
- `Next/NextTests/MarkdownTaskParserTests.swift` - locks down parsing rules and metadata handling.
- `Next/NextTests/VaultWriterTests.swift` - verifies conflict-safe file editing and byte preservation.
- `Next/NextTests/WorkspaceStoreTests.swift` - ensures the store routes calls and rolls back on failure.
- `Next/NextTests/WorkspaceProjectionBuilderTests.swift` - verifies grouping and staging derivation.
- `Next/NextTests/RolloverCoordinatorTests.swift` - verifies overdue task rollover behavior.
- `Next/NextTests/TimelineLayoutEngineTests.swift` - verifies timeline drop math and clamping.
- `Next/NextTests/ScheduleGestureTests.swift` - covers schedule property updates and timing removal.
- `Next/NextTests/AppearanceControllerTests.swift` - confirms appearance persistence.
- `Next/NextTests/ColorPickerTests.swift` - verifies project color frontmatter writes.

# Feature Map

## App Shell And Theme

Files:
- `Next/Next/NextApp.swift`
- `Next/Next/App/AppRootView.swift`
- `Next/Next/ContentView.swift`
- `Next/Next/DesignSystem/Theme/PaperTheme.swift`
- `Next/Next/Shared/Components/WorkspaceScreenShell.swift`
- `Next/Next/Shared/Components/WorkspaceHeader.swift`
- `Next/Next/Shared/Components/PaperIconButton.swift`
- `Next/Next/Shared/Components/TransientBannerView.swift`
- `Next/Next/Shared/Components/AppearanceSettingsButton.swift`
- `Next/Next/Shared/Components/AppearanceSettingsView.swift`

How it works:
- The app boots into a global appearance-aware shell.
- The root view decides whether the user is onboarding or in the linked workspace.
- Shared layout and surface components enforce a consistent paper-like style.

## Vault And Task Pipeline

Files:
- `Next/Next/Core/Contracts/AppProtocols.swift`
- `Next/Next/Core/WorkspaceStore.swift`
- `Next/Next/Core/Workspace/TaskMutationService.swift`
- `Next/Next/Core/Workspace/WorkspaceProjectionBuilder.swift`
- `Next/Next/Core/Workspace/BookmarkStorageService.swift`
- `Next/Next/Core/Workspace/ProjectAccentCatalog.swift`
- `Next/Next/Core/Workspace/OptimisticTaskTransactionStack.swift`
- `Next/Next/Core/Vault/BackgroundVaultWorker.swift`
- `Next/Next/Core/Vault/VaultWriter.swift`
- `Next/Next/Core/Vault/MarkdownFileSystemEngine.swift`
- `Next/Next/Core/Vault/MarkdownTaskParser.swift`
- `Next/Next/Core/Vault/ProjectFrontmatterParser.swift`
- `Next/Next/Core/Vault/RolloverCoordinator.swift`
- `Next/Next/Core/Vault/MidnightRolloverScheduler.swift`
- `Next/Next/Core/Vault/VaultSupportModels.swift`
- `Next/Next/Core/Vault/UserDefaultsBookmarkResolver.swift`
- `Next/Next/Core/Extensions/String+TaskMetadata.swift`

How it works:
- `BackgroundVaultWorker` scans the folder structure, parses tasks, sanitizes malformed checkbox lines, and performs rollover sweeps.
- `WorkspaceProjectionBuilder` turns the parsed task list into the indexes needed by the UI.
- `TaskMutationService` converts UI gestures into markdown mutations and persists them safely.
- `VaultWriter` and `MarkdownFileSystemEngine` preserve surrounding file bytes and line endings.
- `ProjectFrontmatterParser` and `ProjectAccentCatalog` connect note frontmatter to UI color selection.

## To-do Feature

Files:
- `Next/Next/Features/Todo/TodoView.swift`
- `Next/Next/Features/Todo/TaskRowView.swift`

How it works:
- `TodoView` renders grouped project sections and a quick-add composer.
- `TaskRowView` handles inline rename, completion, schedule date display, swipe complete, long-press editing, and the property editor sheet.
- Project colors come from `ProjectAccentCatalog`.
- Task actions route through `WorkspaceStore`, which delegates to `TaskMutationService`.

## Schedule Feature

Files:
- `Next/Next/Features/Schedule/ScheduleView.swift`
- `Next/Next/Features/Schedule/Components/ScheduleTimelineGrid.swift`
- `Next/Next/Features/Schedule/Components/ScheduleBlockView.swift`
- `Next/Next/Features/Schedule/Components/BottomSheet.swift`
- `Next/Next/Features/Schedule/Components/StagingPoolDrawer.swift`
- `Next/Next/Features/Schedule/Components/EditScheduleItemView.swift`
- `Next/Next/Features/Schedule/Models/TimelineLayoutEngine.swift`
- `Next/Next/Features/Schedule/Models/ScheduleModels.swift`

How it works:
- The schedule screen is a 24-hour grid with day columns.
- Unscheduled tasks live in a staging drawer.
- Dragging a staged task into the grid schedules it via a computed time window.
- Dragging or resizing a scheduled block updates the underlying task metadata.
- Double-tap opens an edit sheet that can change title, date, and interval.

## AI Feature

Files:
- `Next/Next/Core/AI/AIWorkspaceStore.swift`
- `Next/Next/Core/AI/AIConversationStore.swift`
- `Next/Next/Features/AI/AIWorkspaceView.swift`
- `Next/Next/Features/AI/Components/AIConversationListView.swift`
- `Next/Next/Features/AI/Components/AIConversationDetailView.swift`
- `Next/Next/Features/AI/Components/AIMessageComposer.swift`
- `Next/Next/Features/AI/Components/AIChatMessageBubble.swift`
- `Next/Next/Features/AI/Components/AIProposalCard.swift`
- `Next/Next/Features/AI/Components/AIConversationListRow.swift`
- `Next/Next/Features/AI/Components/AIConversationEmptyStateView.swift`
- `Next/Next/Features/AI/Components/AICommandCodeBlock.swift`
- `Next/Next/Features/AI/Components/AIWorkspaceSupport.swift`

How it works:
- Conversations are stored locally in `UserDefaults`.
- The default provider is a local mock, so the feature is scaffolded for AI rather than backed by a real network API.
- Commentary replies are appended to the right project note when a match is found.
- Task proposals render as approval cards and only affect vault files after explicit confirmation.

## Shared Interaction Helpers

Files:
- `Next/Next/Core/Extensions/LayoutPerformanceHelpers.swift`
- `Next/Next/Core/Appearance/AppearanceController.swift`
- `Next/Next/Core/SampleData.swift`
- `Next/Next/Features/Workspace/Models/WorkspaceTab.swift`

How it works:
- Gesture and CALayer helpers keep some drag interactions responsive on iOS while staying compile-safe on macOS.
- Appearance mode is persisted globally and reflected throughout the app.

# Developer Notes

Important patterns:
- The app is vault-first. The markdown folder is the canonical state, not an internal model database.
- `WorkspaceStore` is the main boundary between UI and persistence.
- Most view actions are closures that point back to store methods.
- Optimistic updates are the default. The UI changes first, then the file write confirms or rolls back the change.
- File safety depends on line hashes and modification dates, not just line numbers.
- `BackgroundVaultWorker` applies sanitization and rollover on load, so the vault can self-heal without user action.
- Project color data comes from note frontmatter, which keeps visual state close to the project note file itself.
- AI conversations are persisted separately from the vault, in `UserDefaults`, to avoid mixing chat history with task files.

Non-obvious design decisions:
- `TaskMutationService.shared` exists because some sheets are not owned by the same view tree as the store. It is a pragmatic escape hatch, not a pure dependency-injection design.
- `TaskItem.id` is derived from file path plus line number. That is stable enough for the current model, but reloads are required after writes because line movement changes identity.
- `LayoutPerformanceHelpers.swift` contains UIKit-specific gesture optimization and compile-time fallbacks for non-iOS platforms.
- `MockAIProvider` means the AI UI can be exercised without a real backend.
- `AIConversationStore` supports a legacy migration path from `AIConversationEntry` to `Conversation`.
- Several lower-level vault editors, such as `TaskCheckOffEngine` and `TaskTextEditorEngine`, exist as reusable file mutation primitives even though the higher-level service layer is the main path used by the current UI.

Areas likely to change:
- Replacing the mock AI provider with a real model integration.
- Refining the schedule grid gestures and editing UX.
- Reducing the use of the singleton `TaskMutationService.shared`.
- Extending task routing, project detection, or staging heuristics.
- Potentially consolidating the lower-level vault editing helpers if they are no longer needed separately.

# AI Context Summary

`Next` is a markdown-vault workspace app. The most important mental model is that the folder on disk is the source of truth. The UI is a projection over that folder, and all mutations must round-trip back to the file system safely.

If you need to answer almost any architectural question, start with these files:
- `Next/Next/Core/WorkspaceStore.swift`
- `Next/Next/Core/Contracts/AppProtocols.swift`
- `Next/Next/Core/Vault/BackgroundVaultWorker.swift`
- `Next/Next/Core/Workspace/TaskMutationService.swift`
- `Next/Next/Core/Workspace/WorkspaceProjectionBuilder.swift`

Those files explain the full data path:
- the user links a folder
- the bookmark is stored in `UserDefaults`
- the worker scans `General.tasks.md` and `01_Projects/`
- the parser turns lines into `TaskItem` values
- the projection builder creates the indexes the UI needs
- the store publishes those derived values
- the task mutation service applies optimistic updates
- the writer validates line hashes and modification dates before writing
- the worker reloads the vault after a successful write

The app is split into three user-facing areas:
- To-do: grouped tasks, quick-add, inline edits, task property sheets, and project color editing.
- Schedule: a 24-hour timeline, staging pool, drag/drop scheduling, resizing, and schedule item editing.
- AI Chat: local conversation history, commentary responses, task proposals, and approval-driven injection into markdown files.

The most important storage facts:
- There is no SwiftData or Core Data.
- `UserDefaults` is used only for appearance, bookmark data, and AI conversation history.
- Markdown files in the vault are the real data store.
- Project colors are read from and written to note frontmatter in `01_Projects/[Project].md`.

The mutation pipeline is intentionally conservative:
- views call store methods
- the store calls `TaskMutationService`
- the service applies an optimistic model change
- the background worker coordinates the write
- the writer checks the expected line hash and file modification date
- on success, the store reloads the vault
- on conflict, the store rolls back only the affected transaction and shows a banner

This is important for future reasoning:
- if a line moves or another process edits the file, the app prefers correctness over preserving a stale optimistic state
- the file system, not memory, decides final truth

The schedule feature has two layers:
- `ScheduleTimelineGrid` and `ScheduleBlockView` handle the interactive canvas.
- `TimelineLayoutEngine` handles all coordinate math and drop resolution.

The AI layer is intentionally local-first:
- `AIWorkspaceStore` manages conversations and chooses when a response is commentary vs a proposal.
- `AIConversationStore` persists messages locally.
- `MockAIProvider` is the default provider, so there is no real network dependency in the repo today.
- Approved proposals are routed back through `WorkspaceStore`, not written directly from the AI layer.

The biggest implementation details to remember when answering questions:
- `WorkspaceStore` owns vault state and derived projections.
- `TaskMutationService` owns task mutations.
- `BackgroundVaultWorker` owns file-system access and parsing.
- `AIWorkspaceStore` owns conversation state, but not file writes.
- `AppearanceController` owns global theme selection.

If asked where to modify behavior:
- parsing rules: `MarkdownTaskParser`
- write safety: `VaultWriter` and `MarkdownFileSystemEngine`
- task grouping: `WorkspaceProjectionBuilder`
- schedule math: `TimelineLayoutEngine`
- schedule gestures: `ScheduleTimelineGrid` and `ScheduleBlockView`
- task row editing: `TaskRowView`
- project colors: `ProjectFrontmatterParser`, `ProjectAccentCatalog`, and `TodoView`
- AI conversation persistence: `AIConversationStore`
- AI routing and approval: `AIWorkspaceStore`

The codebase is heavily test-backed around the critical seams:
- parser behavior
- conflict-safe file replacement
- store rollback and optimistic updates
- projection grouping
- rollover behavior
- schedule layout math
- appearance persistence
- project color frontmatter writes

That means an external model should trust the tests as the clearest statement of intended behavior when the implementation feels ambiguous.
