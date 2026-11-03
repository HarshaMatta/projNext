> **V2 planning update (2026-11-03):** For the structured-storage and assistant-integration rebuild, start at [the Next V2 delivery hub](planning/next-v2/README.md). This document is retained as historical context; its checkboxes are not the live V2 progress tracker.

# Local-First Vault Calendar Refactor Plan

## Scope
- Tracked source under `Next/Next`
- `Next/Next/MilestoneOnePrototype.swift` is not present in the readable tracked tree and remains out of scope
- iOS behavior is authoritative; macOS and visionOS remain compile-safe fallback targets

## Architecture Map
- `AppRootView` owns:
  - `WorkspaceStore`
  - `AIWorkspaceStore`
  - vault-import presentation state
- `WorkspaceStore` now owns:
  - bookmark restoration
  - security-scoped folder access
  - vault discovery
  - markdown task parsing
  - derived task projections for todo and schedule tabs
  - conflict-safe writes
  - transient banner events
  - rollover lifecycle scheduling
- `WorkspaceTabContainerView` fans into:
  - `TodoView`
  - `ScheduleView`
  - `AIWorkspaceView`
- `AIWorkspaceStore` owns conversation state and provider-driven proposal generation, while all file writes still route through `WorkspaceStore`

## New Core Layers
- Vault access:
  - `VaultAccessing`
  - `WorkspaceStore`
- Markdown parsing and normalization:
  - `MarkdownTaskParsing`
  - `MarkdownTaskParser`
- Conflict-safe mutation:
  - `ConflictSafeWriting`
  - `VaultWriter`
- AI proposal gating:
  - `AIProviding`
  - `AIWorkspaceStore`
  - `MockAIProvider`
- Rollover lifecycle:
  - `RolloverScheduling`
  - `MidnightRolloverScheduler`

## Data Discovery Rules
- Root task file:
  - `General.tasks.md`
- Project note files:
  - `01_Projects/[Project].md`
- Project task files:
  - `01_Projects/[Project].tasks.md`

## Parsing Rules
- Regex-backed parsing covers:
  - checkbox state
  - `status`
  - `date`
  - `time`
  - `rolled`
- Parsed tasks carry:
  - raw line text
  - file URL
  - line number
  - SHA-256 line hash
  - parsed scheduling tokens
  - validation warnings
  - project ownership
- Bare unchecked checkboxes are sanitized to append `[status: active]`
- Unparented checkboxes found in project note files are transferred into `General.tasks.md`

## Prioritized Execution
1. Vault-backed state ownership and bookmark flow
2. Centralized markdown parsing and normalized task model
3. Conflict-safe file mutation and reload lifecycle
4. Todo/schedule tab migration to vault-backed read-only projections
5. iOS-first drag/sheet interaction fixes while preserving cross-platform compile health
6. AI proposal gating and deterministic task routing

## Build Verification Commands
- `xcodebuild -project Next/Next.xcodeproj -scheme Next -destination 'generic/platform=macOS' -derivedDataPath /private/tmp/NextDerivedData-mac-final CODE_SIGNING_ALLOWED=NO build`
- `xcodebuild -project Next/Next.xcodeproj -scheme Next -destination 'generic/platform=iOS' -derivedDataPath /private/tmp/NextDerivedData-ios-final CODE_SIGNING_ALLOWED=NO build`
- `xcodebuild -project Next/Next.xcodeproj -scheme Next -destination 'generic/platform=visionOS' -derivedDataPath /private/tmp/NextDerivedData-vision-final CODE_SIGNING_ALLOWED=NO build`

## Known Caveats
- Build output still emits environment warnings around CoreSimulator, provisioning, and AppIntents metadata, but the final generic macOS, iOS, and visionOS builds succeed.
- The AI layer is scaffold-only in this pass. It supports proposal gating and local persistence, but not a real remote model runtime.
- Manual UI testing was not completed in this pass; verification is compile-based plus code-path review.

