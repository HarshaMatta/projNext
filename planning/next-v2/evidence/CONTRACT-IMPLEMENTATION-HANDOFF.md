# Next V2 contract and implementation handoff

The requested phase is finished: NX-005 is independently reviewed, merged and accepted; database, authentication and native repository implementation have each started with reviewed tested code. This is not completion of all V2 delivery tasks.

## Integrated work

| PR | Result |
| --- | --- |
| [6](https://github.com/HarshaMatta/projNext/pull/6) | Complete personal-workspace/Supabase/Apple/GRDB contract; accepted at `d83813abe67f2dbef66690645b242937b3c163a1` |
| [5](https://github.com/HarshaMatta/projNext/pull/5) | Native check runner and narrow test-window lifetime fix; full macOS441pass/0fail/2expectedskips, Core4pass, iOS app/widget compile |
| [8](https://github.com/HarshaMatta/projNext/pull/8) | Actual credential-free contract validation in CI |
| [10](https://github.com/HarshaMatta/projNext/pull/10) | Private relational schema, real SQL constraints/RLS and migration/backup/restore CI; integrated at `da2ba94d18c4e251621cb7b134e1ec20037ee9fb` |
| [11](https://github.com/HarshaMatta/projNext/pull/11) | Actual JOSE verification and transactional grant-check middleware; integrated at `7c65e5e8b059953d687bfb90a5f91e87ab502563` |
| [12](https://github.com/HarshaMatta/projNext/pull/12) | NextDomain + GRDB NextStorage repository/outbox foundation; integrated at `6a88450` |

The final metadata update names the already-accepted contract v1.0.0/frozen. No operation, schema or selected policy changes. Historical draft filenames and exact original acceptance evidence remain available.

## Verification

- Contract:127 schemas,64 positive/negative payload cases,5 replay/conflict/recovery scenarios,59 reference policy vectors;23 Python tooling tests pass.
- PostgreSQL:51 real SQL assertion calls, atomic forward migration ledger, no-op repeat, changed-hash rejection and exact synthetic dump/restore with matching restored RLS. [Evidence](NX-010.md). Corrected Linux CI and [integrated-main CI](https://github.com/HarshaMatta/projNext/actions/runs/41943973859) pass. A later local integrated rerun was unavailable because Docker had stopped; it is not reported as a pass.
- Authentication:32 actual generated-key ES256/RS256 middleware tests pass, plus type check/lint and real Ubuntu CI. Coordinator independently reran32 on the worker source and integrated main. The store is synthetic; provider/database adapter behavior is not proven. [Evidence](NX-011.md).
- Native repository:5 SwiftTesting tests pass, including a parameterized test over both memory/SQLite backends. Coordinator independently reran exact source `2f054e88747ddc06ed97eec69d6d187d0c2f8411`; integrated package files match it exactly. Tests cover restart/exact outbox bytes, uncertain-send recovery, conflict persistence, account/workspace rejection, invalid-reference rollback, idempotency, injected SQLite transaction failure and independent concurrent writers. [Evidence](NX-020.md).
- The full app baseline is the earlier native follow-up, not a new full-app run for these independent modules. iOS tests remain unsupported by the current app test target; the new package's iOS build has not been verified.

## Remaining work and coordination

Live revision54 reports NX-000/NX-001/NX-005 done,29 tasks planned, no active claims. All unfinished starter claims are released with evidence. NX-006/NX-010/NX-011/NX-020 remain incomplete; merging useful starters does not accept their full criteria.

1. Finish NX-010's complete API/storage mapping and selected Supabase migration/role compatibility review.
2. Finish NX-011's real AuthStore/provider-session/database-lock adapter, then separately authorized Apple/Services-ID/Supabase/callback/consent setup and first-host experiment. Keychain/native sign-in integration remains. No live OAuth receipt is invented.
3. Finish NX-020's canonical ingestion, forward migrations, projections and app repository adapter. Existing UI remains V1; feed/receipts/dispatcher/rebase are later work.
4. Configure native CI capacity and iOS tests; preserve actual contract, PostgreSQL and authentication checks already passing.
5. Start NX-012 only after NX-010 and NX-011 are actually accepted. Respect subsequent sync/import/UI dependencies. Relative recurring-deadline behavior, if desired beyond V1's fixed explicit deadline, needs review before NX-024 generation.

No deployment, paid provisioning, production migration or personal-vault change occurred. Original launch-video work remains outside this integration.
