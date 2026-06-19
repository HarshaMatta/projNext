# Next Developer Report

## Purpose of this document

This report explains the current `Next` application as if it were being handed to an external developer with no prior context. It is meant to answer four questions:

1. What product is this app trying to be?
2. How is the UI organized, and what does each screen do?
3. How does data move through the codebase?
4. Where are the important implementation boundaries, assumptions, risks, and extension points?

This document describes the code as it exists in the repository today.

## High-level product summary

`Next` is a local-first SwiftUI workspace app built around a markdown task vault.

The app lets a user:

- link a local or iCloud-backed folder as a workspace
- parse markdown checkbox tasks from that folder
- group tasks by project
- create, edit, move, delete, complete, and schedule tasks
- visualize scheduled work in a simple day timeline
- drag unscheduled tasks into schedule slots
- maintain lightweight AI chat conversations that can propose tasks or append commentary into project notes

The core idea is that the source of truth is not a database. It is a folder on disk with markdown files that follow a naming convention. The app builds an in-memory model from that folder, renders UI from the model, and writes changes back to the files in a conflict-aware way.

## Product model in one sentence

This is a file-backed task manager whose UI is just a set of views over a markdown vault.

## Repository layout

The repository root is small:

- `Next/`
- `implementation_plan.md`
- `walkthrough.md`

The actual Xcode project lives in `Next/Next.xcodeproj`.

The source target lives in `Next/Next/`.

The test target lives in `Next/NextTests/`.

## Project and target configuration

The Xcode project defines:

- app target: `Next`
- unit test target: `NextTests`

Important project facts from `project.pbxproj`:

- the app target supports `iphoneos`, `iphonesimulator`, `macosx`, `xros`, and `xrsimulator`
- the code is written in SwiftUI
- the app target uses `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`
- user-selected file access is enabled as read-only at the sandbox level, which matches the bookmark-backed vault-linking flow
- the test target is macOS-only

Practical reading of that configuration:

- the product is designed with iOS-first interaction in mind
- macOS and visionOS are compile-safe fallback targets
- not all interactions are equally native across platforms

## The mental model an external developer should adopt

Do not think of this app as:

- a standard CRUD app with a backend
- a pure task app with internal persistence
- a chat app with task features attached

Think of it as:

- a vault parser
- a derived-state engine
- a SwiftUI shell that exposes three main views over the same task graph

Those three views are:

- To-do view
- Schedule view
- AI chat view

## Entry point and app boot flow

The app entry point is `Next/Next/NextApp.swift`.

Responsibilities there:

- create a single `AppearanceController`
- inject it into the environment
- apply the preferred color scheme
- present a global appearance settings sheet

`Next/Next/ContentView.swift` is trivial. It only renders `AppRootView`.

`Next/Next/App/AppRootView.swift` is the real root of the application.

It owns:

- `@StateObject private var workspaceStore = WorkspaceStore()`
- `@StateObject private var aiWorkspaceStore = AIWorkspaceStore()`
- file importer presentation state

The boot behavior is:

1. paint the canvas background
2. if `workspaceStore.isInitialized` is `true`, show the main tab container
3. otherwise, show onboarding
4. on first task, attempt to restore a previously bookmarked vault
5. allow the user to select a folder if no vault is linked
6. show transient banner messages on top of the app

This means the app has a hard dependency on vault initialization. There is no sample dashboard fallback and no anonymous in-memory mode.

## User experience walkthrough

### First launch

The user sees `OnboardingView`.

That screen contains:

- product title
- short explanation of the vault model
- button to link a local workspace folder
- appearance settings button

When the user selects a folder, the app stores a security-scoped bookmark and starts background vault preparation.

### After linking a vault

The user enters `WorkspaceTabContainerView`, which hosts a three-tab workspace:

- To-do
- Schedule
- AI Chat

Navigation is not handled by a standard tab bar. It is handled by a custom bottom dock called `FloatingPaperDock`.

### Ongoing behavior

From then on:

- `WorkspaceStore` is the single source of truth for vault-backed task state
- `AIWorkspaceStore` owns chat state only
- all actual task file mutations still route through `WorkspaceStore`

## Visual design system

The visual system is defined in `Next/Next/DesignSystem/Theme/PaperTheme.swift`.

The design language is intentionally not generic iOS blue-and-white. It aims for a warm paper workspace feel.

Main visual choices:

- canvas/surface layering instead of flat backgrounds
- serif headings via `literarySerif`
- rounded sans text via `editorialSans`
- monospaced metadata and labels via `organicMono`
- light borders and small shadows
- soft green accents for positive or selected states

Important color roles:

- `canvas`: app background
- `surface`: primary card background
- `surfaceMuted`, `surfaceOverlay`, `surfaceEditor`: secondary panels
- `surfaceSuccess`: positive/active selection background
- `matcha`: success accent
- `line`, `softLine`, `emphasisLine`: border hierarchy
- `destructive`, `destructiveStroke`: deletion semantics

Important reusable modifier:

- `paperSurface(...)`

That modifier standardizes:

- rounded corners
- fill
- stroke
- optional shadow

This design system is lightweight. It is not a formal component library, but it is enough to keep the app visually coherent.

## Shared UI infrastructure

### `WorkspaceScreenShell`

File: `Shared/Components/WorkspaceScreenShell.swift`

This is the layout wrapper used across major screens. It standardizes:

- top alignment
- horizontal padding
- top padding
- safe-area bottom padding
- vertical spacing

It is intentionally simple. It avoids deep container abstraction and acts more like a layout frame.

### `WorkspaceHeader`

File: `Shared/Components/WorkspaceHeader.swift`

This is a standard title/detail header with optional trailing content. It is used to keep onboarding and dashboard-like surfaces visually consistent.

### `PaperIconButton`

File: `Shared/Components/PaperIconButton.swift`

This is the standard circular icon button used throughout the app.

### `AppearanceSettingsButton` and `AppearanceSettingsView`

Files:

- `Shared/Components/AppearanceSettingsButton.swift`
- `Shared/Components/AppearanceSettingsView.swift`

This pair exposes global appearance selection. The button also shows a small mode indicator for light/dark overrides.

### `TransientBannerView`

File: `Shared/Components/TransientBannerView.swift`

This is used for short-lived operational messages such as failure or conflict notices.

## Appearance system

The appearance system lives in `Core/Appearance/AppearanceController.swift`.

It defines:

- `AppearanceMode.system`
- `AppearanceMode.light`
- `AppearanceMode.dark`

Responsibilities:

- persist the selected appearance mode to `UserDefaults`
- expose a derived `preferredColorScheme`
- control presentation of the appearance settings sheet

This is cleanly isolated and one of the few parts of the app with direct unit test coverage.

## Main workspace container

`Next/Next/Features/Workspace/WorkspaceTabContainerView.swift` is the top-level UI coordinator after vault initialization.

Responsibilities:

- own the active tab selection
- own schedule span state
- own schedule sheet visibility and detent state
- render the three primary feature views
- conditionally render the custom bottom sheet over the schedule view
- hide the bottom dock while the schedule sheet is visible
- dismiss keyboard when switching tabs
- route a dashboard-originated chat prompt into the AI workspace

Important architectural point:

This file is not doing data work. It is coordinating view composition and navigation state.

## The three product surfaces

## 1. To-do View

Primary file: `Features/Todo/TodoView.swift`

The To-do view is the broadest view of the vault. It groups tasks by project and exposes quick editing.

It contains:

- a header
- a quick-add task card
- a scrollable list of project disclosure groups
- one `TaskRowView` per task

### To-do view state

Local UI state includes:

- expanded project groups
- quick-add expansion state
- draft task text
- selected project
- optional creation of a new project name
- optional scheduled date

This state is UI-only. It does not duplicate vault state beyond temporary form input.

### Quick-add card

The quick-add card is an inline task composer.

It supports:

- entering task text
- choosing an existing project or creating a new one
- optionally attaching a scheduled date

When the user submits:

- input is normalized
- the final project is resolved
- the optional date is converted to `yyyy-MM-dd`
- `workspaceStore.createTask(...)` is called

### Project grouping behavior

Tasks are displayed via `workspaceStore.projectTaskGroups`.

Groups are rendered inside `DisclosureGroup`, so the To-do view is effectively an accordion over project buckets.

If no parsed tasks exist, the screen shows a friendly empty state instead of blank space.

## `TaskRowView`

Primary file: `Features/Todo/TaskRowView.swift`

This is the most interaction-heavy task component in the app.

It supports:

- inline text editing
- completion toggling
- long-press to open a richer property editor
- display of metadata-derived warnings
- display of scheduled date
- iOS-only swipe-to-complete

### Inline edit behavior

The row uses:

- `@FocusState private var isEditing`
- local `draftDescription`

Behavior:

- tapping the description enters edit mode
- losing focus or submitting commits the draft
- empty drafts revert to the original description
- changed drafts call `updateDescription(...)`

### Completion behavior

Completion is represented by both:

- checkbox visuals
- task lifecycle status

The row delegates actual mutation to the store, but it animates the UI locally for responsiveness.

### Warning badges

If the parser detects invalid date or time metadata, the row displays small warning pills rather than silently failing.

That is an important UX clue: invalid metadata is tolerated but surfaced.

### Detail editor sheet

Long-pressing opens `TaskPropertyEditorSheet`.

That sheet supports:

- editing task name
- changing project section
- creating a new project name
- adding, clearing, or changing a scheduled date
- viewing raw metadata
- saving changes
- deleting the task

Note the architecture here:

- the sheet does not mutate files directly
- it returns user intent through closures
- the parent row translates that into store calls

This keeps task operations centralized in `WorkspaceStore`.

## 2. Schedule View

Primary files:

- `Features/Schedule/ScheduleView.swift`
- `Features/Schedule/Components/ScheduleTimelineGrid.swift`
- `Features/Schedule/Components/StagingPoolDrawer.swift`
- `Features/Schedule/Components/BottomSheet.swift`
- `Features/Schedule/Models/ScheduleModels.swift`

The Schedule view is a focused scheduling lens over the same task data.

It does not own scheduling data. It consumes scheduling projections prepared by the store.

### Core UI structure

The screen contains:

- title row
- button to open/close the staging pool
- appearance settings button
- schedule span picker for 1, 2, or 3 visible days
- timeline grid
- bottom sheet staging drawer when active

### Schedule span

`ScheduleSpan` is a small enum that controls how many day columns are visible:

- one day
- two day
- three day

This is a display concern only. The underlying task data does not change.

### Timeline model

The timeline is driven by:

- upcoming days from `ScheduleDay.upcoming()`
- hard-coded hour sectors `9...17`

That means the schedule currently represents a daytime work grid, not a 24-hour or user-configurable calendar.

### Scheduled slot rendering

Each hour/day intersection is an `HourSectorDropZone`.

It can:

- show a scheduled task if one exists at that date and hour
- highlight when it is a drop target
- accept a dropped task id

When a drop occurs:

- the zone resolves the `TaskItem` from the dropped string id
- it computes a `timeWindow` like `13:00-14:00`
- it calls the injected `executeTimelineDrop`
- `ScheduleView` routes that into `workspaceStore.scheduleTask(...)`

### Scheduled task cards

A scheduled task card shows:

- project title
- task description
- rendered time token

This is intentionally compact. The schedule view is not a detail editor.

### Staging pool drawer

The staging drawer is a bottom sheet listing unscheduled tasks.

It groups tasks into:

- `Backlog`
- `Day 1 (Today)`
- `Day 2 (Tomorrow)`
- later dated groups like `Later • 2026-06-20`

Each task tile is draggable via `.draggable(task.id)`.

This is a pure interaction bridge between store-derived staging groups and the timeline drop zones.

### Bottom sheet behavior

The custom `BottomSheet` supports:

- collapsed
- expanded
- super-expanded

It uses a custom drag system instead of only stock SwiftUI gestures. This is one of the most specialized parts of the UI.

## 3. AI Workspace

Primary files:

- `Features/AI/AIWorkspaceView.swift`
- `Core/AI/AIWorkspaceStore.swift`
- `Core/AI/AIConversationStore.swift`

The AI workspace is a local-first chat interface that can either:

- return commentary
- produce task proposals for explicit approval

It is not wired to a real remote AI provider in the current code. The default provider is a mock.

### Why the AI subsystem matters architecturally

The AI feature is intentionally not allowed to mutate task files directly on response generation.

It must either:

- append commentary into a note file through `WorkspaceStore.appendAIContext(...)`
- emit an `AITaskProposal`
- wait for user approval
- then inject the task through `WorkspaceStore.injectApprovedTask(...)`

This is an important safety boundary.

### AI workspace layout

The AI workspace has two adaptive layouts:

- compact layout: list or detail
- regular layout: sidebar plus detail pane

This responsiveness is implemented manually inside `AIWorkspaceView` using size class checks.

### Conversation list

The conversation list view shows:

- recent conversations
- a new chat button
- delete actions
- an optional "View all" expansion

In compact mode, the message composer is attached to the bottom of the conversation list when no chat is open.

### Conversation detail

The conversation detail view shows:

- conversation title
- optional back button in compact mode
- message bubbles
- jump-to-latest button if auto-scroll is disabled by user scrolling
- bottom composer

This is a well-contained chat UI implementation with explicit auto-scroll logic.

### Message bubbles

Each bubble shows:

- sender label
- timestamp
- message text
- optional code block if the message references verification commands
- optional proposal card
- copy-to-clipboard button

### Proposal cards

Proposal cards expose:

- the user-friendly display text
- the preferred project title or fallback `General`
- the raw proposed task line
- an `Approve` button

Approving a proposal routes through `AIWorkspaceStore.confirmProposal(...)`, which then delegates to `WorkspaceStore.injectApprovedTask(...)`.

### Message composer performance choice

The composer intentionally stores keystroke state locally:

- `@State private var localDraft = ""`

There is even an inline comment explaining the purpose:

- avoid re-rendering the full workspace on every edit

That is a good example of pragmatic UI performance thinking in this codebase.

## Core domain model

The domain model sits primarily in `Core/Vault/VaultSupportModels.swift`.

Important types:

- `TaskLifecycleStatus`
- `TaskFormatWarning`
- `TaskItem`
- `ProjectTaskGroup`
- `ProjectVaultRoute`
- `VaultSnapshot`
- `ConflictSafeLineMutation`
- `ConflictSafeLineDeletion`
- `ConflictSafeWriteResult`
- `PendingCheckboxTransfer`
- `Conversation`
- `ChatMessage`
- `AITaskProposal`

## `TaskItem` is the central model

`TaskItem` is the most important type in the app.

It carries:

- stable id
- raw source line
- display description
- project title
- source file URL
- source line number
- source line hash
- source file modification date
- checkbox state
- explicit and effective status
- scheduled date
- scheduled time window
- rollover count
- parser warnings
- whether it belongs to the general task file

This is much richer than a normal todo item. It is intentionally a bridge between:

- file representation
- parsed semantics
- UI needs
- write-conflict detection

## Vault format and file conventions

The vault rules are encoded in `BackgroundVaultWorker` inside `VaultWriter.swift`.

The expected structure is:

- root folder
- `General.tasks.md`
- `01_Projects/`
- `01_Projects/[Project].md`
- `01_Projects/[Project].tasks.md`

Interpretation:

- `General.tasks.md` is the global/general task file
- a project note file is `[Project].md`
- a project task file is `[Project].tasks.md`

Project discovery is filename-driven. There is no manifest.

## Markdown task format

The parser expects markdown checkbox lines like:

```text
- [ ] Write report [status: active]
- [x] Ship release [status: completed]
- [ ] Plan meeting [status: scheduled] [date: 2026-06-14] [time: 09:00-10:00]
```

Recognized metadata tokens:

- `status`
- `date`
- `time`
- `rolled`

Parser behavior is centralized in `Core/Extensions/String+TaskMetadata.swift`.

## Markdown parser behavior

`MarkdownTaskParser` uses regexes for:

- checkbox lines
- status token
- date token
- time token
- rolled token
- generic metadata matching

### Important parsing rules

- only markdown checkbox lines are considered tasks
- bare checkbox tasks without a `status` token are sanitized to add `[status: active]`
- invalid date and time tokens generate warnings
- if the checkbox is checked, the effective status becomes completed even if metadata says otherwise
- if warnings exist, effective status is forced back to active
- the displayed task description strips metadata tokens and checkbox syntax

This makes the parser both tolerant and opinionated.

## Active sanitization and normalization on load

This is one of the most important architectural behaviors in the app.

The vault load process is not passive.

When `BackgroundVaultWorker.loadSnapshotAndParse(...)` runs, it may:

- create missing vault structure
- sanitize unchecked task lines to ensure status metadata
- scan note files for checkbox lines and transfer them into `General.tasks.md`
- roll overdue tasks forward to today and increment their `rolled` token

Then it reloads again after applying mutations.

That means "loading the vault" can produce writes.

A developer extending this area must understand that startup and refresh are allowed to normalize the filesystem.

## WorkspaceStore: the center of the application

Primary file: `Core/WorkspaceStore.swift`

`WorkspaceStore` is the most important class in the codebase.

It is:

- `@MainActor`
- `ObservableObject`
- the owner of vault lifecycle
- the owner of task projections
- the owner of task mutation APIs
- the place where UI-facing optimism and disk-facing conflict handling meet

### Published state

It publishes:

- `isInitialized`
- `rootFolderURL`
- `projectTaskGroups`
- `bannerMessage`
- `projectRoutes`
- `cachedStagingGroups`

### Internal indexes

It also maintains private indexes for speed and derived behavior:

- `tasksByID`
- `scheduledTasksByDateAndHourIndex`
- `stagingTasksByDateIndex`
- `stagingBacklogTasks`

These make the feature views thin. The views do not re-derive vault state themselves.

### Vault lifecycle responsibilities

`WorkspaceStore` handles:

- restoring the saved bookmark
- linking a selected folder
- starting/stopping security-scoped resource access
- triggering vault preparation
- reloading vault contents
- scheduling midnight rollover refreshes

### Task mutation API

Public mutation methods include:

- `scheduleTask`
- `completeTask`
- `toggleTaskCompletion`
- `updateTaskDescription`
- `updateTaskScheduledDate`
- `deleteTask`
- `moveTask`
- `assignDate`
- `createTask`
- `appendAIContext`
- `injectApprovedTask`

This is effectively the application service layer.

## Optimistic UI and rollback strategy

The store uses optimistic updates for task mutations.

Pattern:

1. push a snapshot of current tasks onto a transaction stack
2. rebuild derived state immediately with the optimistic change
3. perform the disk mutation in the background
4. if the write succeeds, reload the vault
5. if the write conflicts or fails, restore the previous snapshot and show a banner

This strategy lives mainly in:

- `applyOptimisticLineMutation(...)`
- `persistMutation(...)`
- `persistDeletion(...)`
- `handleWriteResult(...)`
- `pushSnapshot()`
- `revertState(dueTo:)`

This is a good balance between responsiveness and safety for a local file-backed app.

## Conflict-safe file writing

Primary file: `Core/Vault/VaultWriter.swift`

`VaultWriter` implements low-level conflict-aware writes.

The main protections are:

- re-read the current file
- verify the line number still exists
- compare the current line hash to the expected hash
- compare the file modification date to the expected modification date

If those checks fail, the write returns `.conflict` instead of overwriting.

Supported operations:

- replace line
- delete line
- append line

### Why this matters

This app is built for local and potentially iCloud-backed files.

That means concurrent or background file changes are realistic. The write model is explicitly designed around that.

## Background vault worker

Also in `VaultWriter.swift`, `BackgroundVaultWorker` is an `actor` that wraps:

- coordinated reads
- coordinated writes
- vault discovery
- parsing
- sanitation
- rollover sweeps
- file creation helpers

It uses `NSFileCoordinator` and security-scoped bookmark re-resolution.

This is the code that turns a user-selected folder into the structured input the rest of the app expects.

## File coordination and sandboxing

The app uses security-scoped bookmarks and coordinated file access because the user selects a folder outside the app sandbox.

Important implications:

- file access is permissioned
- access must be re-established on restore
- bookmark staleness is handled
- root access is started and stopped deliberately

A developer changing vault access should treat this area as platform-sensitive and correctness-sensitive.

## AI subsystem architecture

### `AIWorkspaceStore`

This store owns:

- in-memory conversation list
- selected conversation
- currently responding conversation id
- interaction with the provider

Responsibilities:

- create/select/delete conversations
- append user and assistant messages
- request provider responses
- confirm proposals
- persist conversation changes

### `AIConversationStore`

This is a persistence helper using `UserDefaults`.

It stores:

- array of `Conversation`

It also migrates a legacy storage format based on `AIConversationEntry`.

This is a small but thoughtful compatibility feature.

### `MockAIProvider`

The current provider is intentionally simple.

Behavior:

- if the prompt looks task-oriented, return a proposal
- otherwise, return commentary text prefixed with `Strategic note:`

Project routing behavior:

- if the prompt mentions a known project title, use that as preferred project
- otherwise, leave routing loose and let the workspace store resolve the destination

This means the AI feature is presently a scaffold, not a production model integration.

## Routing heuristics for tasks and AI context

The store uses a token-overlap heuristic to choose the best project route.

It:

- tokenizes user text and project titles
- lowercases
- strips punctuation
- ignores short tokens
- computes overlap ratio

This is used for:

- appending AI commentary into a project note
- deciding where an approved AI-generated task should be written

Important behavior:

- if routing confidence is below `0.90`, injected tasks fall back to `General.tasks.md`

That makes the system conservative.

## Scheduling semantics

The app distinguishes three task states in practice:

- active and unscheduled
- dated or fully scheduled
- completed

Derived scheduling buckets are built in `WorkspaceStore.rebuildDerivedState(...)`.

Logic:

- tasks with both date and hour slot go into the timeline slot map
- tasks with date but no hour go into date staging groups
- tasks with no date go into the backlog staging group
- completed tasks are omitted from schedule staging projections

This makes the schedule screen a specialized filtered projection rather than a separate store.

## Rollover behavior

The app contains automatic rollover logic for overdue, incomplete tasks.

It lives in `BackgroundVaultWorker.applyRolloverSweepIfNeeded(...)`.

Behavior:

- for each incomplete task with a scheduled date before today
- advance the date until it reaches today
- increment or create the `rolled` token
- write the updated line back

Separately, `MidnightRolloverScheduler` schedules a refresh at the next local midnight and reschedules itself after firing.

This is a subtle but important product behavior. Tasks are not left stranded in the past by default.

## Specialized performance and interaction code

Primary file: `Core/Extensions/LayoutPerformanceHelpers.swift`

This file contains custom gesture and layer-transform helpers, especially for the bottom sheet drag behavior.

Notable elements:

- `NonReactiveState`
- `AxisLockedPanGestureRecognizer`
- `DirectionalPanGesture`
- `CALayerDirectTransformModifier`
- `bypassRenderingEngineDrag(...)`

Purpose:

- reduce SwiftUI layout churn during drag
- lock gestures to an intended axis
- manipulate backing layers directly for smoother sheet movement

This is the most custom low-level UI infrastructure in the codebase. A new developer should treat it carefully.

## Testing state

The current automated test coverage is minimal.

There is one test file:

- `NextTests/AppearanceControllerTests.swift`

It verifies:

- default mode is system
- persisted mode restores correctly
- changing the mode persists to `UserDefaults`

What is not covered by tests:

- vault parsing
- conflict-safe writing
- rollover
- task routing
- schedule grouping
- AI conversation behavior
- UI interaction paths

That means correctness currently relies mostly on code design and manual validation, not automated safety nets.

## Legacy or currently unreferenced infrastructure

Two files stand out as lower-level editing engines that do not appear to be used by the current main task flow:

- `Core/Vault/TaskTextEditorEngine.swift`
- `Core/Vault/TaskCheckOffEngine.swift`

Those files implement direct line-location and mutation logic over UTF-8 file data, including collision detection.

However, the live task mutation path in the current app goes through:

- `TaskRowView`
- `TodoView`
- `WorkspaceStore`
- `BackgroundVaultWorker`
- `VaultWriter`

Practical conclusion:

- treat `WorkspaceStore` plus `VaultWriter` as the authoritative mutation path
- treat the two standalone engines as either legacy infrastructure, future utility code, or code left behind from an earlier architecture

An external developer should verify whether those engines are still desired before building new features on top of them.

## Build verification observed during this review

What was confirmable from the project metadata:

- project target names and build configs are valid
- the app target is multi-platform
- the tests target is macOS-only

What was attempted:

- `xcodebuild -project Next/Next.xcodeproj -scheme Next -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/next-report-derived CODE_SIGNING_ALLOWED=NO build`

Observed result in this environment:

- the build reached asset compilation and other normal build phases
- it failed in this sandbox because `actool` reported no available simulator runtimes for `iphonesimulator`
- the failure appears environmental, not obviously source-level

This is worth communicating to any external developer: source understanding is strong, but build verification in this review environment was only partial.

## Codebase strengths

- clear separation between UI state and vault state
- strong centralization of mutations in `WorkspaceStore`
- pragmatic conflict-safe write design
- thoughtful local-first architecture
- parser is compact and understandable
- UI uses derived projections instead of duplicating logic in views
- AI writes are gated behind explicit user approval
- appearance system is isolated and testable

## Codebase pressure points

- `WorkspaceStore.swift` is very large and carries many responsibilities
- `AIWorkspaceView.swift` is also very large and contains multiple subviews in one file
- `VaultWriter.swift` contains both low-level write logic and a large background worker
- there is very little automated test coverage
- some behavior is convention-based and undocumented outside the code
- vault loading can mutate files, which may surprise maintainers if not clearly understood

## Suggested mental ownership map for an external developer

If you are debugging a problem, use this map first.

### Problem: app does not open or cannot find tasks

Start with:

- `AppRootView`
- `WorkspaceStore`
- `BackgroundVaultWorker.buildSnapshot(...)`
- `BackgroundVaultWorker.parseTasks(...)`

### Problem: task text, completion, move, delete, or schedule changes do not persist

Start with:

- `TaskRowView`
- `TodoView`
- `WorkspaceStore` mutation methods
- `VaultWriter`

### Problem: project grouping or schedule grouping is wrong

Start with:

- `WorkspaceStore.rebuildDerivedState(...)`
- `TaskItem` fields
- `MarkdownTaskParser`

### Problem: AI behavior is odd

Start with:

- `AIWorkspaceView`
- `AIWorkspaceStore`
- `MockAIProvider`
- `WorkspaceStore.appendAIContext(...)`
- `WorkspaceStore.injectApprovedTask(...)`

### Problem: bottom sheet drag or schedule interaction feels broken

Start with:

- `BottomSheet`
- `LayoutPerformanceHelpers`
- `ScheduleView`
- `ScheduleTimelineGrid`

## Extension points

The most realistic future changes are:

### Replace mock AI with a real provider

The abstraction already exists:

- `AIProviding`

A production provider could be injected into `AIWorkspaceStore` without redesigning the UI.

### Expand metadata vocabulary

The parser is centralized enough that adding tokens like:

- priority
- owner
- tags
- estimate

would be straightforward, though the UI and sort/group logic would also need updates.

### Add tests around the actual product logic

Highest-value test targets would be:

- markdown parsing
- write conflict handling
- rollover behavior
- task routing
- derived schedule grouping

### Split oversized files

The most natural refactors would be:

- extract task mutation services from `WorkspaceStore`
- split `AIWorkspaceView` subviews into separate files
- split `BackgroundVaultWorker` from `VaultWriter`

### Make schedule configurable

Right now the grid is fixed to:

- three upcoming days max
- hours 9 through 17

A richer scheduling model would likely require new domain types, not just UI changes.

## Recommended onboarding path for a new developer

Read files in this order:

1. `Next/Next/NextApp.swift`
2. `Next/Next/App/AppRootView.swift`
3. `Next/Next/Core/WorkspaceStore.swift`
4. `Next/Next/Core/Extensions/String+TaskMetadata.swift`
5. `Next/Next/Core/Vault/VaultSupportModels.swift`
6. `Next/Next/Core/Vault/VaultWriter.swift`
7. `Next/Next/Features/Todo/TodoView.swift`
8. `Next/Next/Features/Todo/TaskRowView.swift`
9. `Next/Next/Features/Schedule/ScheduleView.swift`
10. `Next/Next/Features/Schedule/Components/ScheduleTimelineGrid.swift`
11. `Next/Next/Core/AI/AIWorkspaceStore.swift`
12. `Next/Next/Features/AI/AIWorkspaceView.swift`
13. `Next/Next/Core/Extensions/LayoutPerformanceHelpers.swift`

That reading order follows the app from boot, to state, to file model, to major UI surfaces, to specialized interaction code.

## Bottom-line architecture summary

At its core, `Next` is a vault-backed state machine with three UI projections.

The most important facts to retain are:

- the filesystem is the source of truth
- `WorkspaceStore` is the operational heart of the app
- parsing and sanitization happen during load
- writes are optimistic but conflict-aware
- schedule data is derived, not separately stored
- AI is locally persisted, mock-driven, and approval-gated
- the UI is intentionally custom-styled and lightly performance-tuned

If an external developer understands those points, the rest of the codebase becomes much easier to navigate.
