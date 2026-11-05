-- All values are synthetic. Supabase Auth itself is not exercised.
BEGIN;
INSERT INTO next_private.accounts(user_id) VALUES
 ('11111111-1111-4111-8111-111111111111'),('22222222-2222-4222-8222-222222222222');
INSERT INTO next_private.workspaces(id,owner_user_id) VALUES
 ('workspace-a','11111111-1111-4111-8111-111111111111'),('workspace-b','22222222-2222-4222-8222-222222222222');
INSERT INTO next_private.entities(workspace_id,id,entity_type) VALUES
 ('workspace-a','project-a','project'),('workspace-b','project-b','project'),
 ('workspace-a','rule-a','recurrence_rule'),
 ('workspace-a','task-a','task'),('workspace-a','task-instant','task'),('workspace-a','task-legacy','task'),
 ('workspace-a','task-linked','task'),('workspace-b','task-b','task'),
 ('workspace-a','session-a','work_session'),('workspace-a','session-legacy','work_session'),
 ('workspace-a','source-a','source_reference'),('workspace-a','connection-a','connection'),
 ('workspace-a','plan-a','effect_plan'),('workspace-a','proposal-a','proposal'),
 ('workspace-a','run-a','run'),('workspace-a','import-a','import_session');
INSERT INTO next_private.projects(workspace_id,id,title,notes_markdown)
 VALUES ('workspace-a','project-a','Synthetic 🧪','Preserve café / 漢字'),('workspace-b','project-b','Other synthetic owner','');
INSERT INTO next_private.recurrence_rules(workspace_id,id,frequency,anchor,time_zone_id,anchor_local_date,anchor_day_of_month,template)
 VALUES ('workspace-a','rule-a','monthly','scheduled','America/New_York','2028-01-31',31,
 '{"taskData":{"title":"Monthly fixture","descriptionMarkdown":"","projectId":"project-a","parentId":null,"sortKey":"a","due":{"kind":"date","date":"2028-01-31"},"priority":null,"estimateSeconds":null,"tags":[],"links":[]},"sessions":[]}');
INSERT INTO next_private.tasks(workspace_id,id,project_id,sort_key,title,due_kind,due_date)
 VALUES ('workspace-a','task-a','project-a','a','Fixture café 漢字 🧪','date','2028-02-29');
INSERT INTO next_private.tasks(workspace_id,id,sort_key,title,due_kind,due_at)
 VALUES ('workspace-a','task-instant','b','Instant remains independent','instant','2026-11-01T05:30:00Z');
INSERT INTO next_private.tasks(workspace_id,id,sort_key,title,status,completed_at,recurrence_kind,legacy_frequency,legacy_anchor,spent_seconds)
 VALUES ('workspace-a','task-legacy','c','Historical completion','completed',NULL,'legacy_unlinked','monthly','scheduled',0);
INSERT INTO next_private.tasks(workspace_id,id,sort_key,title,recurrence_kind,rule_id,occurrence_key,occurrence_index)
 VALUES ('workspace-a','task-linked','d','Linked occurrence','linked','rule-a','2028-01-31',0);
INSERT INTO next_private.tasks(workspace_id,id,project_id,sort_key,title)
 VALUES ('workspace-b','task-b','project-b','a','Other owner private fixture');
INSERT INTO next_private.work_sessions(workspace_id,id,task_id,timing_kind,start_at,end_at,time_zone_id)
 VALUES ('workspace-a','session-a','task-a','resolved','2026-11-01T05:30:00Z','2026-11-01T06:00:00Z','America/New_York');
INSERT INTO next_private.work_sessions(workspace_id,id,task_id,timing_kind,local_date,start_minute,end_minute)
 VALUES ('workspace-a','session-legacy','task-legacy','legacy_local_unresolved','2026-11-01',90,120);
INSERT INTO next_private.source_refs(workspace_id,id,target_entity_id,target_entity_type,provider,source_container_id,source_item_id,observed_at)
 VALUES ('workspace-a','source-a','task-a','task','fixture','https://example.invalid/source/漢字','item/1',now());
INSERT INTO next_private.connections(workspace_id,id,provider,client_id,capabilities,include_inbox)
 VALUES ('workspace-a','connection-a','fixture','https://example.invalid/oauth/client',ARRAY['read','routine_write','submit_proposals'],true);
INSERT INTO next_private.connection_projects(workspace_id,connection_id,project_id) VALUES ('workspace-a','connection-a','project-a');
INSERT INTO next_private.entity_project_scopes(workspace_id,entity_id,project_id) VALUES ('workspace-a','task-a','project-a');
INSERT INTO next_private.effect_plans(workspace_id,id,payload_sha256,origin,connection_id,requires_review,review_reasons,status,effects)
 VALUES ('workspace-a','plan-a',repeat('a',64),'connector','connection-a',true,ARRAY['protected_field'],'awaiting_review',
 '[{"mutationId":"m-fixture","workspaceId":"workspace-a","entityId":"task-a","action":"update_task","expectedRevision":1,"data":{"title":"Proposed synthetic change"}}]');
INSERT INTO next_private.plan_targets(workspace_id,plan_id,target_id) VALUES ('workspace-a','plan-a','task-a');
INSERT INTO next_private.proposals(workspace_id,id,plan_id,payload_sha256,status,review_reasons)
 VALUES ('workspace-a','proposal-a','plan-a',repeat('a',64),'pending',ARRAY['protected_field']);
INSERT INTO next_private.proposal_sources(workspace_id,proposal_id,source_id) VALUES ('workspace-a','proposal-a','source-a');
INSERT INTO next_private.sync_runs(workspace_id,id,connection_id,occurrence_key,status)
 VALUES ('workspace-a','run-a','connection-a','fixture-window-1','running');
INSERT INTO next_private.import_sessions(workspace_id,id,manifest_sha256,preview_sha256,source_container_id,ready_to_commit,expires_at)
 VALUES ('workspace-a','import-a',repeat('b',64),repeat('c',64),'vault-fixture',true,now()+interval '1 hour');
INSERT INTO next_private.import_mappings(workspace_id,source_container_id,source_record_id,entity_id,import_session_id)
 VALUES ('workspace-a','vault-fixture','record-1','task-legacy','import-a');
INSERT INTO next_private.import_evidence(workspace_id,source_container_id,source_record_id,evidence)
 VALUES ('workspace-a','vault-fixture','record-1','{"rawLine":"- [x] Historical completion 🧪","rawArtifactRef":"synthetic-native-bundle"}');
INSERT INTO next_private.field_states(workspace_id,task_id,field,last_writer_kind,last_mutation_id,protected,protected_at)
 VALUES ('workspace-a','task-a','title','owner','m-old',true,now());
SELECT next_private.allocate_sequence('workspace-a');
INSERT INTO next_private.change_events(workspace_id,change_id,sequence,entity_id,revision,kind,record,expires_at)
 VALUES ('workspace-a','change-1',1,'task-a',1,'upsert','{"id": "task-a", "workspaceId": "workspace-a", "revision": 1, "createdAt": "2026-11-04T13:00:00Z", "updatedAt": "2026-11-04T13:00:00Z", "deletedAt": null, "projectId": "project-a", "parentId": null, "sortKey": "a1", "title": "Fixture café 漢字 🧪", "descriptionMarkdown": "Imported synthetic task; original source retained separately.", "status": "open", "completedAt": null, "due": {"kind": "date", "date": "2028-02-29"}, "priority": "P1", "estimateSeconds": 5400, "spentSeconds": 900, "tags": ["focus"], "links": ["https://example.invalid/spec"], "recurrence": null, "fieldStates": [], "purgeAfter": null}'::jsonb,now()+interval '2160 hours');
INSERT INTO next_private.mutation_receipts(workspace_id,principal_id,mutation_id,receipt_id,actor_id,action,entity_id,entity_type,
 before_revision,after_revision,change_id,sequence,payload_sha256)
 VALUES ('workspace-a','11111111-1111-4111-8111-111111111111','m-1','receipt-1','11111111-1111-4111-8111-111111111111',
 'create_task','task-a','task',0,1,'change-1',1,repeat('d',64));
INSERT INTO next_private.task_history(workspace_id,id,task_id,actor_id,actor_kind,before_revision,after_revision,changed_fields,record,expires_at)
 VALUES ('workspace-a','history-1','task-a','11111111-1111-4111-8111-111111111111','owner',0,1,ARRAY['title'],
 '{"id": "task-a", "workspaceId": "workspace-a", "revision": 1, "createdAt": "2026-11-04T13:00:00Z", "updatedAt": "2026-11-04T13:00:00Z", "deletedAt": null, "projectId": "project-a", "parentId": null, "sortKey": "a1", "title": "Fixture café 漢字 🧪", "descriptionMarkdown": "Imported synthetic task; original source retained separately.", "status": "open", "completedAt": null, "due": {"kind": "date", "date": "2028-02-29"}, "priority": "P1", "estimateSeconds": 5400, "spentSeconds": 900, "tags": ["focus"], "links": ["https://example.invalid/spec"], "recurrence": null, "fieldStates": [], "purgeAfter": null}'::jsonb,now()+interval '2160 hours');
INSERT INTO next_private.snapshot_leases(workspace_id,id,user_id,cutoff_sequence,expires_at)
 VALUES ('workspace-a','snapshot-a','11111111-1111-4111-8111-111111111111',1,now()+interval '24 hours');
COMMIT;
