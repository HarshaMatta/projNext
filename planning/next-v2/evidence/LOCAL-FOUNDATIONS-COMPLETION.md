# Local foundations completion — 2026-11-05

This completes the approved local implementation stage. The database task is accepted; native and authentication increments are integrated with their remaining acceptance gates explicit.

## Integrated deliverables

| Work | Integrated evidence | Result |
| --- | --- | --- |
| Native storage/projections | [PR14](https://github.com/HarshaMatta/projNext/pull/14), `c6bd85896d8c591aea5c04412b19ebc33615019f` | v1→v2 outbox associations, frozen migration fixture, canonical ingestion/conflict preservation, stable task/session projections |
| Schema/mapping | [PR15](https://github.com/HarshaMatta/projNext/pull/15), `31701736ea0f7a0dd26d083e2c133cfe650ed75f` | 22 schemas/228 properties mapped; typed and full-import roundtrips; immutable preview storage and grant-lock safeguards |
| PostgreSQL authorization | [PR17](https://github.com/HarshaMatta/projNext/pull/17), `bd75bd7f639c7d6490fe649752d2cebcdf0ba571` | Real transaction-backed store, verified session/client lookup, tenant context, scoped grants, ordering, timeout and pool cleanup |

All increments received independent Sol review before guarded merge. Existing work was preserved. Implementation and review agents were configured as `gpt-6.1-sol` with high reasoning; runtime model metadata was unavailable, so no stronger actual-model claim is made. Astra sessions stayed stopped and no worker spawned agents.

## Reproducible validation

- Native exact code `86a54c22c3eb28aee6b8f7ee456d01f5ea078d10`:12 SwiftTesting tests pass, including original coverage, canonical values, memory/SQLite parity, migration failure/reopen and exact queued-byte preservation. Independent reviewer reran the suite. Retained iOS Simulator build contains arm64+x86_64; runtime/UI testing is not claimed. [Receipts](NX-020.md).
- Schema exact code `f3f844685a2bf0c6ba9770f86cc863b974f61248`:75 SQL assertions plus12 Auth-helper checks, four forward migrations, populated upgrade, repeat/hash drift,15 typed records across9 schemas, two full frozen import payload roundtrips, deterministic contention and exact dump/restore. Earlier migration hashes are unchanged. [Integrated-main CI](https://github.com/HarshaMatta/projNext/actions/runs/41984528967) passes. [Receipts](NX-010.md).
- Independent schema review found a preview row-replacement retention defect. A new forward migration restricted application-role deletion and made preview identity immutable. Regression tests now deny replacement/identity movement while preserving whole-payload clearing and separately privileged final purge. The reviewer verified the correction; its completed report was recorded on the PR when its comment-posting session was interrupted.
- Auth exact code `e7b7ad397f9813dc0f9f58ef19cebc018285426f`:Deno2.9.6 typecheck/lint,32 JWT unit tests and18 real PostgreSQL scenarios pass. A fresh Sol reviewer independently reran the clean head. Covers current scope, correct identity/expiry/client association, project/Inbox/moves, atomic grant versions, rollback, statement/lock timeouts, pool cleanup and deterministic transaction ordering. [Integrated-main CI](https://github.com/HarshaMatta/projNext/actions/runs/41986143875) passes. [Receipts](NX-011.md).
- Provider compatibility uses a clearly labelled Supabase Auth v2.197.0 interface fixture. Upstream session RLS denies the helper by default. Positive policies are test-only; actual reader updates remain denied. Product migrations do not alter provider policies or claim hosted compatibility.

## Acceptance and remaining gates

NX-010 was accepted only after independent assessment of all four catalog criteria, merge, byte-equivalent reviewed schema files and successful main CI. [Acceptance event](https://github.com/HarshaMatta/projNext/commit/d01021c044679f1bcc30dddf0115c4d828ee8ff7).

NX-011 is planned/unassigned after the local increment: approved provider policy/grant provisioning, hosted adapter verification and first-host Apple/OAuth remain. Its owner grant methods are trusted primitives; a future shared mutation boundary must supply expected-revision/idempotency checks before routes are mounted. [Return/handoff event](https://github.com/HarshaMatta/projNext/commit/e0c4851ab4c62dbb5736f002622b30bc1ed2ccb6).

NX-020 is planned/unassigned: app/UI integration, importer, network/feed/receipt/reconciliation and iOS runtime verification remain separate work. Existing app behavior is unchanged.

NX-012 remains blocked by NX-011. No dependency or catalog change was made to start it.

Our work claims are released. At live revision83 an independent external Gemini contributor owns NX-006 (`gemini-flash-ci-01`); that claim was preserved, not released or represented as this team's completed work. No overlapping native builds are scheduled by this team.

No cloud provisioning, callback/consent deployment, production migration or personal-vault change occurred. The launch-video checkout was left outside this integration.
