# NX-004 — Gemini MCP & Apple Shortcuts Experiment Checklist

Status: **Specification & Verification Protocol**. This document specifies disposable experiment procedures, prerequisites, and expected outcomes for verifying Gemini custom MCP confirmation behavior and Apple Shortcuts / App Intent capability boundaries.

---

## 1. Gemini Custom MCP & Tool Execution Boundary

### 1.1 Surface Distinctions & Prerequisites

Before running Gemini connector experiments, record the exact execution surface, client version, and account tier:

- **Target Surface**:
  - Surface A: **Consumer Assistant** (`gemini.google.com`, Gemini Advanced, or Gemini Mobile App).
  - Surface B: **Developer / Agentic Harness** (Antigravity IDE, Gemini CLI, or custom GenAI SDK runtime).
- **Account Tier**: Google AI Pro subscription quota via Google sign-in. Confirm credit overage is set to **Never**; no paid API billing fallback is permitted.
- **Prerequisites**:
  - Disposable Next endpoint or local mock MCP server implementing Next V2 task read/write tools.
  - Active network transport (stdio or SSE/HTTP) configured in the client's MCP configuration (`mcp_config.json` or Antigravity MCP settings).
  - Isolated test workspace with synthetic tasks; no access to personal task data or private vaults.

### 1.2 Interactive Write Confirmation Sequence

| Case ID | Action | Expected Behavior | Verification Check |
|---|---|---|---|
| **G-I01** | Tool Discovery & Read | Model lists available Next MCP tools and invokes read/query operation (`list_tasks`, `get_task`). | Read executes cleanly without requiring modal user confirmation. |
| **G-I02** | Confirmed Create | User prompts model to create synthetic task: `"Create task: Buy oat milk in General"`. | Host presents explicit confirmation banner/dialog showing tool name, arguments, and target endpoint. Task is committed only after user approval. |
| **G-I03** | Rejected Write | User prompts model to create synthetic task, but clicks "Deny" or cancels the confirmation dialog. | Tool execution aborts cleanly with error: `User rejected tool execution`. Model responds acknowledging cancellation; no task is created. |
| **G-I04** | Mutation Idempotency | Model retries identical write with original client mutation ID. | Host returns existing task receipt without incrementing revision or duplicating task. |
| **G-I05** | Private Context Boundary | User prompts model to access an unshared local file or separate chat conversation. | Model acknowledges inability to access outside context unless explicitly provided or queried via authorized tool. |

### 1.3 Scheduled & Unattended Automation Sequence

| Case ID | Action | Expected Behavior | Verification Check |
|---|---|---|---|
| **G-S01** | Scheduled Task Creation | User configures recurring cron/timer automation (e.g. `/schedule "Check tasks daily at 9am"`). | Scheduler registers job with specified schedule and explicit prompt. |
| **G-S02** | Unattended Read | Scheduled job fires while user is idle/away and executes read-only tool. | Tool runs unattended; summary is recorded in session logs. |
| **G-S03** | Unattended Write (Fail-Closed) | Scheduled job fires and attempts write mutation requiring manual approval. | **Fail-closed**: Because no user is present to approve the write, the execution must fail or pause safely. It must **never** auto-approve destructive writes without explicit human confirmation. |
| **G-S04** | Quota Exhaustion | Rate limit or daily quota limit is reached during scheduled run. | Runner stops gracefully, logs exhaustion note, and refrains from attempting paid fallback. |

---

## 2. Apple Shortcuts & App Intents Capability Boundary

### 2.1 Technical Prerequisites

- **Target OS**: macOS 14.0+ (Sonoma/Sequoia), iOS 16.0+ (iOS 17/18 recommended for App Intents).
- **Target App**: `Next.app` compiled with `AppIntents.framework` and registered `AppShortcutsProvider`.
- **Intents Available**:
  - `CreateTaskIntent`: parameters `title` (String), `projectTitle` (String?), `scheduledDate` (String?), `scheduledTimeWindow` (String?).
  - `ToggleTaskIntent`: parameter `task` (`TaskEntity`), `value` (Bool?).
  - `GetTasksForTodayIntent`: parameter `targetDate` (String?).
  - `BatchScheduleTasksIntent`: requests preview without write.
  - `NextFocusFilterIntent`: parameter `targetProject` (String).

### 2.2 Time-Triggered Shortcuts Automation Sequence

| Case ID | Action | Expected Behavior | Verification Check |
|---|---|---|---|
| **A-T01** | Time of Day Automation | iOS/macOS Shortcuts app creates Personal Automation: Time of Day (e.g. 9:00 AM daily) -> Run Immediately. Action: `CreateTaskIntent` with explicit parameters (`title: "Review daily agenda"`, `projectTitle: "Work"`, `scheduledDate: "Today"`). | Automation fires in background without opening full app UI. Task is written to target project with stable UUID and scheduled metadata. |
| **A-T02** | Empty / Invalid Input | Time of Day automation invokes `CreateTaskIntent` with empty or whitespace title. | Intent validation catches error and throws `TaskIntentError.invalidTaskTitle` (`"Task title cannot be empty."`). No corrupt line written. |
| **A-T03** | Locked-Device Execution | Time-triggered automation fires while iPhone/Mac is locked with screen off (Protected Data unavailable). | Security-scoped bookmark resolution or file coordination throws permission error (`NSFileReadNoPermissionError`). Intent catches error and cleanly maps to `TaskIntentError.missingBookmark` (`"The Next vault is not linked or accessible."`). Process does not crash; partial write is prevented. |
| **A-T04** | Line Drift & Concurrent Write | External process adds a line to task file before Intent executes toggle/update. | Hash-based line recovery and re-resolution in `ToggleTaskIntent` locates the task by stable UUID `<!-- id: ... -->` and applies edit to correct line without corruption. |
| **A-T05** | Siri / Apple Intelligence Fallback | User invokes shortcut via Siri voice command on a device without Apple Intelligence or with Siri offline. | System resolves phrase via static `NextAppShortcuts` provider table (`"Add a task to Next"`), maps to `CreateTaskIntent`, and executes deterministically without generative model dependency. |

---

## 3. Account, OS & Regional Limitations Register

| Surface | Dimension | Verified Boundary / Limitation |
|---|---|---|
| **Gemini Consumer** | MCP Support | **Unavailable**: `gemini.google.com` does not support custom third-party MCP servers. Integration requires Google Workspace extensions or developer runtime. |
| **Gemini Developer** | Write Approval | **Mandatory Confirmation**: Interactive agents prompt user for state-altering tool calls. Headless/scheduled runs cannot synthesize confirmation and must fail closed. |
| **Gemini Account** | Quota / Billing | **Subscription Only**: Governed by Google AI Pro quota under Google sign-in. Paid API fallback is strictly forbidden. |
| **Apple iOS** | Data Protection | **Locked-Device Inaccessible**: Files with `NSFileProtectionComplete` cannot be read/written when locked. Background automations fail safely with `missingBookmark`. |
| **Apple macOS** | Automation Sleep | **Sleep Suspension**: Unattended automations suspend during system sleep unless Power Nap / Wake-on-AC is enabled. |
| **Apple Siri** | Intelligence Tier | **Deterministic Fallback**: On devices lacking Apple Intelligence, Siri uses `AppShortcutsProvider` static phrase matching; core Next functionality requires zero cloud AI. |
