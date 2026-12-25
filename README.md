# Next

Next is a native personal work-planning app for keeping tasks, projects, and
time commitments in one dependable workspace. Its current direction is to help
people see what is left in a project, decide what to do next, and fit that work
into the time they actually have. Authorized assistants can contribute through
explicit integrations, but core planning does not depend on AI.

The current product direction and release scope are described in the
[MVP release PRD](planning/next-v2/MVP_RELEASE_PRD.md). It prioritizes iPhone,
native macOS, and an adaptive iPad experience, with a project list/timeline and
ChatGPT as the initial external assistant integration. The PRD is a product
contract, not proof that every feature or integration is released.

## Project status

This repository contains an actively evolving application, its backend, and
assistant-connection surfaces. Some legacy UI and Markdown/vault code still
coexist with the account-backed workspace. Check the
[Inbox pilot matrix](planning/next-v2/INBOX_PILOT.md) and the relevant test
evidence before treating an entry point or provider capability as verified.
Planning documents describe intended behavior; they do not by themselves
establish a hosted deployment, provider access, or release readiness.

## How the app works

### Workspace and data model

The signed-in workspace is built around structured **tasks**, **projects**, and
scheduled **work sessions**. Tasks can live in the Inbox or a project; sessions
book time against tasks. The native app presents that data through Today,
project, and schedule workflows, including the project list/timeline and
Make Time planning surfaces.

The app uses a local SQLite database, via GRDB, as an account-bound cache and
durable edit queue. Supabase PostgreSQL is the intended authoritative store for
confirmed account data. This separation lets the app retain edits while offline
and keeps local drafts distinct from server-confirmed revisions.

### A native edit and sync cycle

1. A SwiftUI screen or App Intent asks the repository to make a structured
   change. The request carries a stable mutation ID and the revision it expects
   to update.
2. The local repository validates and stages the request in SQLite. The
   workspace can show the pending value without pretending the server has
   confirmed it.
3. `SyncEngine` sends queued requests through `URLSessionSyncTransport` to the
   versioned Supabase gateway. A successful response includes a mutation
   receipt and canonical server data; the repository applies the confirmation
   and advances its sync cursor.
4. The client pulls later changes by cursor. If a cursor can no longer be used,
   it can recover from a server snapshot while keeping unacknowledged outbox
   entries available for replay.
5. Revision conflicts and permission failures remain visible for resolution;
   unrelated queued changes can continue. Retries reuse the original mutation
   identity and request bytes rather than silently creating a second write.

The server checks identity, workspace scope, grants, revisions, and idempotency
at the mutation boundary. PostgreSQL commits domain changes and their durable
receipts/change history together. Native, assistant, and automation entry
points are designed to use these shared rules rather than writing around them.

### Assistant connections and proposals

The gateway exposes authenticated task and planning operations, including an
MCP endpoint for supported assistant clients. Owners explicitly authorize a
connection and its scope. Routine permitted changes can use the shared mutation
path; protected or higher-impact changes can be submitted for owner review.
Owner corrections and revocation are part of the authorization model.

Connector documentation explains each provider's setup and known limitations:
[ChatGPT](connectors/chatgpt/README.md) and
[Muse](connectors/muse/README.md). Local code or fixture tests are not the same
as a verified live provider connection; use the dated evidence and pilot matrix
for current capability claims.

### Scheduling and legacy data

Scheduling logic works with task estimates, deadlines, availability, time zones,
and existing sessions to propose placements. The user can review a proposed
change before it is saved. Calendar access is intended to inform busy-time
planning; it is not a request to write events to the external calendar.

Markdown is still used for rich task descriptions and as a legacy import/export
format. It is not the V2 source of truth for account task state. Import flows
capture and preview legacy data before applying it. The repository still
contains V1-era code and tests, so inspect callers and migration behavior before
removing code based only on names such as `Vault` or `Markdown`.

## Repository map

| Path | What lives there |
| --- | --- |
| [`Next/Next`](Next/Next) | SwiftUI app, account/session handling, workspace UI, scheduling, App Intents, and app-side services |
| [`Next/NextStorage`](Next/NextStorage) | `NextDomain` contracts and projections, plus `NextStorage` SQLite/GRDB persistence, migrations, and sync |
| [`Next/NextCore`](Next/NextCore) | Shared app logic used by the app and widgets |
| [`Next/nextWidget`](Next/nextWidget) | Widget and Live Activity extension |
| [`Next/Next.xcodeproj`](Next/Next.xcodeproj) | iOS and macOS app project and schemes |
| [`supabase/functions`](supabase/functions) | Deno/TypeScript Edge gateway, authentication, OAuth consent, MCP, mutations, sync, proposals, and run endpoints |
| [`supabase/migrations`](supabase/migrations) | PostgreSQL schema and forward migrations |
| [`connectors`](connectors) | Provider-specific connector setup and capability notes |
| [`proxy/vercel`](proxy/vercel) | Optional HTTP proxy for MCP and domain-verification routes |
| [`docs`](docs) | Static connection, consent, account-management, privacy, terms, and support pages |
| [`planning/next-v2`](planning/next-v2) | Current product/architecture plans, contracts, task catalog, acceptance evidence, and operations guidance |
| [`tools`](tools) | Native checks, contract/schema validators, synthetic test helpers, and coordination utilities |

The `planning/next-v2` documents are the current V2 delivery references.
Historical root reports and V1 plans may be useful as background, but are not
the current product contract.

## Build and test

### Native app

Open [`Next/Next.xcodeproj`](Next/Next.xcodeproj) in Xcode and select the `Next`
scheme. A configured build needs the app's Supabase URL and publishable key
(`NEXT_SUPABASE_URL` and `NEXT_SUPABASE_PUBLISHABLE_KEY` build settings), Apple
Sign In, and the appropriate signing and app-group entitlements. Use a
development Supabase project; never put service-role keys or private
credentials in the app or repository.

The focused Swift package suites can be run from the repository root:

```bash
swift test --package-path Next/NextCore
swift test --package-path Next/NextStorage
```

For the repository's native validation, use:

```bash
python3 tools/native_checks.py
```

This runner requires macOS and the Xcode version it checks for (currently
Xcode 27.1), and it requires a clean checkout so its recorded commit identifies
the tested source. Its default checks are the full macOS suite, `NextCore`
tests, and an iOS Simulator build; it does not claim to run iOS UI tests or
backend/provider acceptance.

### Gateway and backend tests

The Edge Function source is under `supabase/functions`. It uses Deno and defines
these local tasks in `deno.json`:

```bash
cd supabase/functions
deno task check:auth
deno task lint:auth
deno task test:auth
deno task test:mcp
```

The PostgreSQL-backed auth tasks (`test:auth:postgres` and
`test:auth:apple`) require a local PostgreSQL test database and its documented
test configuration. CI workflows run focused contract, schema, auth, mutation,
and native checks; a passing focused check is not equivalent to end-to-end
release verification.

## Configuration and deployment

The app plist reads `NEXT_SUPABASE_URL` and
`NEXT_SUPABASE_PUBLISHABLE_KEY` from Xcode build settings. The Edge gateway
requires server-side database, issuer, audience, OAuth, and MCP configuration;
keep private values in the deployment platform's secret store. Example public
connection configuration is in
[`docs/connect/config.example.json`](docs/connect/config.example.json).

This README does not authorize or document a production deployment. Before
operating hosted services, use the
[V2 operations runbook](planning/next-v2/operations/RUNBOOK.md), review the
current deployment evidence, and obtain the required release authorization.

## Current project references

- [V2 delivery hub](planning/next-v2/README.md)
- [MVP release PRD](planning/next-v2/MVP_RELEASE_PRD.md)
- [Implementation plan](planning/next-v2/IMPLEMENTATION_PLAN.md)
- [Decisions](planning/next-v2/DECISIONS.md)
- [Task catalog and acceptance checklists](planning/next-v2/TASKS.md)
- [Inbox pilot promise and verification matrix](planning/next-v2/INBOX_PILOT.md)
- [Working agreement](planning/next-v2/WORKING_AGREEMENT.md)
