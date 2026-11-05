# Frozen API to storage mapping

Contract: accepted NX-005 v1, `openapi.draft.json` at `d83813abe67f2dbef66690645b242937b3c163a1`. Every property of the canonical records below is accounted for. `e` is `entities`, `t` is the typed table named in each query in `tests/canonical-projections.json`. Queries are test projections, not exposed gateway endpoints.

SQL enforces tenant/type/temporal/identity constraints; full nested JSON schema and business policy validation remain service responsibilities. JSONB retains JSON values, Unicode, array order and explicit nulls, not original whitespace/key order/duplicate keys. Original source bytes remain owner-retained through `rawArtifactRef`.

`preview_payload` stores the frozen LegacyImportRequest and draft source-record/ID mappings. Preparation creates no live task/session/project or committed mapping. Ready requires a payload. Legacy hash-only previews become unready on upgrade. Once a payload exists, request/mapping, hashes, source container, exceptions, readiness and expiry are immutable; commit only adds commit metadata. Expiry or linked-content purge can erase the whole blob with `ready_to_commit=false`; a server-managed invalidation marker then prevents payload restoration. Gateway DELETE on import-session bodies is revoked, and workspace/ID are immutable even after invalidation; only a separate privileged lifecycle purge may physically delete the body. Committed mappings stay in `import_mappings` with live entity FKs. Purging the import-session body removes its preview blob under existing deferred body/purge constraints.

A production purge worker must scrub every related plaintext surface, including preview requests, effects/templates, source/evidence, history, change records and snapshots. The schema does not implement that worker. Minimal IDs/revisions/hash receipts and deletion scope markers may remain.

## Project

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `e.id` | lifetime identity |
| `workspaceId` | `e.workspace_id` | lifetime identity |
| `revision` | `e.revision` | lifetime identity |
| `createdAt` | `e.created_at` | purge-scoped content |
| `updatedAt` | `e.updated_at` | purge-scoped content |
| `deletedAt` | `e.deleted_at` | lifetime identity |
| `title` | `t.title` | purge-scoped content |
| `notesMarkdown` | `t.notes_markdown` | purge-scoped content |
| `palette` | `t.palette` | purge-scoped content |
| `purgeAfter` | `e.purge_after` | purge-scoped content |

## Task

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `e.id` | lifetime identity |
| `workspaceId` | `e.workspace_id` | lifetime identity |
| `revision` | `e.revision` | lifetime identity |
| `createdAt` | `e.created_at` | purge-scoped content |
| `updatedAt` | `e.updated_at` | purge-scoped content |
| `deletedAt` | `e.deleted_at` | lifetime identity |
| `projectId` | `t.project_id` | purge-scoped content |
| `parentId` | `t.parent_id` | purge-scoped content |
| `sortKey` | `t.sort_key` | purge-scoped content |
| `title` | `t.title` | purge-scoped content |
| `descriptionMarkdown` | `t.description_markdown` | purge-scoped content |
| `status` | `t.status` | purge-scoped content |
| `completedAt` | `t.completed_at` | purge-scoped content |
| `due` | `CASE t.due_kind WHEN 'date' THEN jsonb_build_object('kind','date','date',t.due_date) WHEN 'instant' THEN jsonb_build_object('kind','instant','at',t.due_at) ELSE NULL END` | purge-scoped content |
| `priority` | `t.priority` | purge-scoped content |
| `estimateSeconds` | `t.estimate_seconds` | purge-scoped content |
| `spentSeconds` | `t.spent_seconds` | purge-scoped content |
| `tags` | `t.tags` | purge-scoped content |
| `links` | `t.links` | purge-scoped content |
| `recurrence` | `CASE t.recurrence_kind WHEN 'linked' THEN jsonb_build_object('kind','linked','ruleId',t.rule_id,'occurrenceKey',t.occurrence_key,'occurrenceIndex',t.occurrence_index) WHEN 'legacy_unlinked' THEN jsonb_build_object('kind','legacy_unlinked','frequency',t.legacy_frequency,'anchor',t.legacy_anchor,'timeZoneId',t.legacy_time_zone_id) ELSE NULL END` | purge-scoped content |
| `fieldStates` | `coalesce((SELECT jsonb_agg(jsonb_build_object('field',f.field,'lastWriterKind',f.last_writer_kind,'lastMutationId',f.last_mutation_id,'protected',f.protected,'protectedAt',f.protected_at) ORDER BY f.field) FROM next_private.field_states f WHERE f.workspace_id=t.workspace_id AND f.task_id=t.id),'[]'::jsonb)` | purge-scoped content |
| `purgeAfter` | `e.purge_after` | purge-scoped content |

## WorkSession

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `e.id` | lifetime identity |
| `workspaceId` | `e.workspace_id` | lifetime identity |
| `revision` | `e.revision` | lifetime identity |
| `createdAt` | `e.created_at` | purge-scoped content |
| `updatedAt` | `e.updated_at` | purge-scoped content |
| `deletedAt` | `e.deleted_at` | lifetime identity |
| `taskId` | `t.task_id` | purge-scoped content |
| `timing` | `CASE t.timing_kind WHEN 'resolved' THEN jsonb_build_object('kind','resolved','startAt',t.start_at,'endAt',t.end_at,'timeZoneId',t.time_zone_id) ELSE jsonb_build_object('kind','legacy_local_unresolved','localDate',t.local_date,'startMinute',t.start_minute,'endMinute',t.end_minute,'timeZoneId',t.time_zone_id) END` | purge-scoped content |
| `purgeAfter` | `e.purge_after` | purge-scoped content |

## SourceReference

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `e.id` | lifetime identity |
| `workspaceId` | `e.workspace_id` | lifetime identity |
| `revision` | `e.revision` | lifetime identity |
| `createdAt` | `e.created_at` | purge-scoped content |
| `updatedAt` | `e.updated_at` | purge-scoped content |
| `deletedAt` | `e.deleted_at` | lifetime identity |
| `entityType` | `t.target_entity_type` | purge-scoped content |
| `entityId` | `t.target_entity_id` | purge-scoped content |
| `provider` | `t.provider` | purge-scoped content |
| `sourceAccountId` | `t.source_account_id` | purge-scoped content |
| `sourceContainerId` | `t.source_container_id` | purge-scoped content |
| `sourceItemId` | `t.source_item_id` | purge-scoped content |
| `url` | `t.url` | purge-scoped content |
| `observedAt` | `t.observed_at` | purge-scoped content |
| `purgeAfter` | `e.purge_after` | purge-scoped content |

## RecurrenceRule

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `e.id` | lifetime identity |
| `workspaceId` | `e.workspace_id` | lifetime identity |
| `revision` | `e.revision` | lifetime identity |
| `createdAt` | `e.created_at` | purge-scoped content |
| `updatedAt` | `e.updated_at` | purge-scoped content |
| `deletedAt` | `e.deleted_at` | lifetime identity |
| `frequency` | `t.frequency` | purge-scoped content |
| `interval` | `t.interval_count` | purge-scoped content |
| `anchor` | `t.anchor` | purge-scoped content |
| `timeZoneId` | `t.time_zone_id` | purge-scoped content |
| `purgeAfter` | `e.purge_after` | purge-scoped content |
| `anchorLocalDate` | `t.anchor_local_date` | purge-scoped content |
| `anchorDayOfMonth` | `t.anchor_day_of_month` | purge-scoped content |
| `editPolicy` | `t.edit_policy` | purge-scoped content |
| `monthEndPolicy` | `t.month_end_policy` | purge-scoped content |
| `dstGapPolicy` | `t.dst_gap_policy` | purge-scoped content |
| `dstFoldPolicy` | `t.dst_fold_policy` | purge-scoped content |
| `template` | `t.template` | purge-scoped content |

## Connection

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `e.id` | lifetime identity |
| `workspaceId` | `e.workspace_id` | lifetime identity |
| `revision` | `e.revision` | lifetime identity |
| `createdAt` | `e.created_at` | purge-scoped content |
| `updatedAt` | `e.updated_at` | purge-scoped content |
| `deletedAt` | `e.deleted_at` | lifetime identity |
| `provider` | `t.provider` | purge-scoped content |
| `clientId` | `t.client_id` | purge-scoped content |
| `grant` | `jsonb_build_object('capabilities',t.capabilities,'projects',jsonb_build_object('projectIds',coalesce((SELECT jsonb_agg(p.project_id ORDER BY p.project_id) FROM next_private.connection_projects p WHERE p.workspace_id=t.workspace_id AND p.connection_id=t.id),'[]'::jsonb),'includeInbox',t.include_inbox))` | purge-scoped content |
| `grantVersion` | `t.grant_version` | purge-scoped content |
| `status` | `t.status` | purge-scoped content |
| `revokedAt` | `t.revoked_at` | purge-scoped content |
| `schedule` | `t.schedule` | purge-scoped content |

## EffectPlan

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `e.id` | lifetime identity |
| `workspaceId` | `e.workspace_id` | lifetime identity |
| `revision` | `e.revision` | lifetime identity |
| `createdAt` | `e.created_at` | purge-scoped content |
| `updatedAt` | `e.updated_at` | purge-scoped content |
| `deletedAt` | `e.deleted_at` | lifetime identity |
| `effects` | `t.effects` | purge-scoped content |
| `payloadSha256` | `t.payload_sha256` | purge-scoped content |
| `origin` | `t.origin` | purge-scoped content |
| `connectionId` | `t.connection_id` | purge-scoped content |
| `runId` | `t.run_id` | purge-scoped content |
| `requiresReview` | `t.requires_review` | purge-scoped content |
| `reviewReasons` | `t.review_reasons` | purge-scoped content |
| `proposalId` | `(SELECT p.id FROM next_private.proposals p WHERE p.workspace_id=t.workspace_id AND p.plan_id=t.id)` | purge-scoped content |
| `status` | `t.status` | purge-scoped content |
| `targetEntityIds` | `(SELECT jsonb_agg(p.target_id ORDER BY p.target_id) FROM next_private.plan_targets p WHERE p.workspace_id=t.workspace_id AND p.plan_id=t.id)` | purge-scoped content |

## Proposal

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `e.id` | lifetime identity |
| `workspaceId` | `e.workspace_id` | lifetime identity |
| `revision` | `e.revision` | lifetime identity |
| `createdAt` | `e.created_at` | purge-scoped content |
| `updatedAt` | `e.updated_at` | purge-scoped content |
| `deletedAt` | `e.deleted_at` | lifetime identity |
| `planId` | `t.plan_id` | purge-scoped content |
| `payloadSha256` | `t.payload_sha256` | purge-scoped content |
| `targetEntityIds` | `(SELECT jsonb_agg(p.target_id ORDER BY p.target_id) FROM next_private.plan_targets p WHERE p.workspace_id=t.workspace_id AND p.plan_id=t.plan_id)` | purge-scoped content |
| `sourceReferenceIds` | `coalesce((SELECT jsonb_agg(p.source_id ORDER BY p.source_id) FROM next_private.proposal_sources p WHERE p.workspace_id=t.workspace_id AND p.proposal_id=t.id),'[]'::jsonb)` | purge-scoped content |
| `status` | `t.status` | purge-scoped content |
| `reviewReasons` | `t.review_reasons` | purge-scoped content |
| `decisionAt` | `t.decision_at` | purge-scoped content |
| `approvedByUserId` | `t.approved_by_user_id` | purge-scoped content |

## Run

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `e.id` | lifetime identity |
| `workspaceId` | `e.workspace_id` | lifetime identity |
| `revision` | `e.revision` | lifetime identity |
| `createdAt` | `e.created_at` | purge-scoped content |
| `updatedAt` | `e.updated_at` | purge-scoped content |
| `deletedAt` | `e.deleted_at` | lifetime identity |
| `connectionId` | `t.connection_id` | purge-scoped content |
| `occurrenceKey` | `t.occurrence_key` | purge-scoped content |
| `scheduledFor` | `t.scheduled_for` | purge-scoped content |
| `startedAt` | `t.started_at` | purge-scoped content |
| `finishedAt` | `t.finished_at` | purge-scoped content |
| `status` | `t.status` | purge-scoped content |
| `effectPlanId` | `t.effect_plan_id` | purge-scoped content |
| `counts` | `jsonb_build_object('observed',t.observed,'applied',t.applied,'proposed',t.proposed,'rejected',t.rejected)` | purge-scoped content |
| `errorCode` | `t.error_code` | purge-scoped content |
| `sourceHealth` | `t.source_health` | purge-scoped content |

The preview and evidence blobs are private, owner-only service surfaces; connectors must never receive them. RLS enforces workspace isolation, while the future service enforces the owner-only operation rule.

## ImportPreview

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `importSessionId` | `import_sessions.id` | purge-scoped preparation |
| `workspaceId` | `import_sessions.workspace_id` | purge-scoped preparation |
| `revision` | `entities.revision` | purge-scoped preparation |
| `manifestSha256` | `import_sessions.manifest_sha256` | purge-scoped preparation |
| `previewSha256` | `import_sessions.preview_sha256` | purge-scoped preparation |
| `entityIds` | `derive unique request.records[].entityId from preview_payload; never create live entities` | purge-scoped preparation |
| `exceptions` | `import_sessions.exceptions` | purge-scoped preparation |
| `readyToCommit` | `import_sessions.ready_to_commit; requires preview_payload` | purge-scoped preparation |
| `expiresAt` | `import_sessions.expires_at` | purge-scoped preparation |

## MutationReceipt

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `receiptId` | `mutation_receipts.receipt_id` | lifetime minimal replay metadata; no plaintext |
| `mutationId` | `mutation_receipts.mutation_id` | lifetime minimal replay metadata; no plaintext |
| `workspaceId` | `mutation_receipts.workspace_id` | lifetime minimal replay metadata; no plaintext |
| `actorId` | `mutation_receipts.actor_id` | lifetime minimal replay metadata; no plaintext |
| `action` | `mutation_receipts.action` | lifetime minimal replay metadata; no plaintext |
| `entityType` | `mutation_receipts.entity_type` | lifetime minimal replay metadata; no plaintext |
| `entityId` | `mutation_receipts.entity_id` | lifetime minimal replay metadata; no plaintext |
| `beforeRevision` | `mutation_receipts.before_revision` | lifetime minimal replay metadata; no plaintext |
| `afterRevision` | `mutation_receipts.after_revision` | lifetime minimal replay metadata; no plaintext |
| `changeId` | `mutation_receipts.change_id` | lifetime minimal replay metadata; no plaintext |
| `sequence` | `mutation_receipts.sequence` | lifetime minimal replay metadata; no plaintext |
| `committedAt` | `mutation_receipts.committed_at` | lifetime minimal replay metadata; no plaintext |
| `outcome` | `mutation_receipts.outcome` | lifetime minimal replay metadata; no plaintext |
| `payloadSha256` | `mutation_receipts.payload_sha256` | lifetime minimal replay metadata; no plaintext |

## Workspace

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `workspaces.id` | account lifetime |
| `ownerUserId` | `workspaces.owner_user_id` | account lifetime |
| `kind` | `constant personal` | account lifetime |
| `createdAt` | `workspaces.created_at` | account lifetime |

## FieldState

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `field` | `field_states.field` | durable until task purge; independent of history |
| `lastWriterKind` | `field_states.last_writer_kind` | durable until task purge; independent of history |
| `lastMutationId` | `field_states.last_mutation_id` | durable until task purge; independent of history |
| `protected` | `field_states.protected` | durable until task purge; independent of history |
| `protectedAt` | `field_states.protected_at` | durable until task purge; independent of history |

## HistoryEntry

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `task_history.id` | 90 days maximum; scrub content at linked entity purge |
| `entityId` | `task_id` | 90 days maximum; scrub content at linked entity purge |
| `workspaceId` | `task_history.workspace_id` | 90 days maximum; scrub content at linked entity purge |
| `actorId` | `task_history.actor_id` | 90 days maximum; scrub content at linked entity purge |
| `actorKind` | `task_history.actor_kind` | 90 days maximum; scrub content at linked entity purge |
| `changedAt` | `changed_at` | 90 days maximum; scrub content at linked entity purge |
| `beforeRevision` | `task_history.before_revision` | 90 days maximum; scrub content at linked entity purge |
| `afterRevision` | `task_history.after_revision` | 90 days maximum; scrub content at linked entity purge |
| `changedFields` | `task_history.changed_fields` | 90 days maximum; scrub content at linked entity purge |
| `record` | `task_history.record` | 90 days maximum; scrub content at linked entity purge |

## ChangeEvent

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `changeId` | `change_events.change_id` | 90 days maximum; scrub content at linked entity purge |
| `workspaceId` | `change_events.workspace_id` | 90 days maximum; scrub content at linked entity purge |
| `sequence` | `change_events.sequence` | 90 days maximum; scrub content at linked entity purge |
| `entityType` | `join entities.entity_type` | 90 days maximum; scrub content at linked entity purge |
| `entityId` | `change_events.entity_id` | 90 days maximum; scrub content at linked entity purge |
| `revision` | `change_events.revision` | 90 days maximum; scrub content at linked entity purge |
| `kind` | `change_events.kind` | 90 days maximum; scrub content at linked entity purge |
| `record` | `change_events.record` | 90 days maximum; scrub content at linked entity purge |

## MinimalTombstone

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `id` | `entities.id` | lifetime minimal identity; no plaintext |
| `workspaceId` | `entities.workspace_id` | lifetime minimal identity; no plaintext |
| `entityType` | `entity_type` | lifetime minimal identity; no plaintext |
| `revision` | `entities.revision` | lifetime minimal identity; no plaintext |
| `deletedAt` | `entities.deleted_at` | lifetime minimal identity; no plaintext |
| `purgedAt` | `entities.purged_at` | lifetime minimal identity; no plaintext |
| `scopeProjectIds` | `entity_project_scopes.project_id ordered set` | lifetime minimal identity; no plaintext |

## Principal

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `kind` | `derived by verified JWT/session/current connection and workspace transaction; kind` | request context only |
| `subjectUserId` | `derived by verified JWT/session/current connection and workspace transaction; subjectUserId` | request context only |
| `workspaceId` | `derived by verified JWT/session/current connection and workspace transaction; workspaceId` | request context only |
| `connectionId` | `derived by verified JWT/session/current connection and workspace transaction; connectionId` | request context only |
| `clientId` | `derived by verified JWT/session/current connection and workspace transaction; clientId` | request context only |
| `actorId` | `derived by verified JWT/session/current connection and workspace transaction; actorId` | request context only |

## Profile

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `principal` | `derived Principal` | request context only |
| `workspace` | `workspaces joined by verified owner subject` | account lifetime |

## ImportRecordEvidence

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `importSessionId` | `import_evidence.evidence.importSessionId (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `sourceContainerId` | `import_evidence.evidence.sourceContainerId (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `sourceRecordId` | `import_evidence.evidence.sourceRecordId (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `entityId` | `import_evidence.evidence.entityId (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `sourceRelativePath` | `import_evidence.evidence.sourceRelativePath (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `sourceLineNumber` | `import_evidence.evidence.sourceLineNumber (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `sourceFileSha256` | `import_evidence.evidence.sourceFileSha256 (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `sourceLineSha256` | `import_evidence.evidence.sourceLineSha256 (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `rawArtifactRef` | `import_evidence.evidence.rawArtifactRef (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `rawLine` | `import_evidence.evidence.rawLine (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `originalStableId` | `import_evidence.evidence.originalStableId (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `checkboxCompleted` | `import_evidence.evidence.checkboxCompleted (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `explicitStatus` | `import_evidence.evidence.explicitStatus (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `warnings` | `import_evidence.evidence.warnings (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |
| `observedFileModifiedAt` | `import_evidence.evidence.observedFileModifiedAt (full frozen JSON object); draft copy in preview_payload.request.sourceEvidence` | purge-scoped linked content |

## LegacyImportRequest

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `mutationId` | `import_sessions.preview_payload.request.mutationId (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `importSessionId` | `import_sessions.preview_payload.request.importSessionId (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `workspaceId` | `import_sessions.preview_payload.request.workspaceId (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `sourceContainerId` | `import_sessions.preview_payload.request.sourceContainerId (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `manifestSha256` | `import_sessions.preview_payload.request.manifestSha256 (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `records` | `import_sessions.preview_payload.request.records (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `sourceEvidence` | `import_sessions.preview_payload.request.sourceEvidence (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `exceptions` | `import_sessions.preview_payload.request.exceptions (full frozen JSON; service validates nested schema)` | purge-scoped content |

## RecurrenceTemplate

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `taskData` | `recurrence_rules.template.taskData (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `sessions` | `recurrence_rules.template.sessions (full frozen JSON; service validates nested schema)` | purge-scoped content |

## RunSchedule

| API property | Stored or derived value | Retention |
| --- | --- | --- |
| `owner` | `connections.schedule.owner (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `timeZoneId` | `connections.schedule.timeZoneId (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `localWindows` | `connections.schedule.localWindows (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `enabled` | `connections.schedule.enabled (full frozen JSON; service validates nested schema)` | purge-scoped content |
| `missedRunPolicy` | `connections.schedule.missedRunPolicy (full frozen JSON; service validates nested schema)` | purge-scoped content |
