
CREATE FUNCTION pg_temp.require(ok boolean,message text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'assertion failed: %',message; END IF; END $$;
CREATE FUNCTION pg_temp.expect_error(statement text,wanted text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE actual text;
BEGIN
  BEGIN
    EXECUTE statement;
    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS actual=RETURNED_SQLSTATE;
    IF actual=wanted THEN RETURN; END IF;
    RAISE EXCEPTION 'wanted SQLSTATE %, got %: %',wanted,actual,SQLERRM;
  END;
  RAISE EXCEPTION 'expected SQLSTATE %, statement succeeded',wanted;
END $$;
-- Each failed transaction must leave neither metadata nor payload behind.
SELECT pg_temp.expect_error($q$INSERT INTO next_private.entities(workspace_id,id,entity_type) VALUES ('workspace-a','orphan','task')$q$,'23514');
SELECT pg_temp.require(NOT EXISTS(SELECT FROM next_private.entities WHERE id='orphan'),'orphan registry rollback');
SELECT pg_temp.expect_error($q$INSERT INTO next_private.entities(workspace_id,id,entity_type) VALUES ('workspace-a','project-a','task')$q$,'23505');
SELECT pg_temp.expect_error($q$INSERT INTO next_private.entities(workspace_id,id,entity_type) VALUES ('workspace-a','bad/ID','task')$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.tasks SET project_id='project-b' WHERE id='task-a'$q$,'23503');
SELECT pg_temp.expect_error($q$UPDATE next_private.tasks SET parent_id='task-b' WHERE id='task-a'$q$,'23503');
SELECT pg_temp.expect_error($q$UPDATE next_private.tasks SET parent_id='project-a' WHERE id='task-a'$q$,'23503');
SELECT pg_temp.expect_error($q$UPDATE next_private.work_sessions SET task_id='task-b' WHERE id='session-a'$q$,'23503');
SELECT pg_temp.expect_error($q$INSERT INTO next_private.connection_projects(workspace_id,connection_id,project_id) VALUES('workspace-a','connection-a','project-b')$q$,'23503');
SELECT pg_temp.expect_error($q$UPDATE next_private.proposals SET approved_by_user_id='22222222-2222-4222-8222-222222222222' WHERE id='proposal-a'$q$,'23503');
SELECT pg_temp.expect_error($q$UPDATE next_private.tasks SET due_date=NULL WHERE id='task-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.tasks SET due_kind=NULL WHERE id='task-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.tasks SET recurrence_kind=NULL WHERE id='task-linked'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.work_sessions SET end_at=NULL WHERE id='session-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.work_sessions SET end_at=start_at WHERE id='session-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.work_sessions SET time_zone_id='Invalid/Fixture' WHERE id='session-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.entities SET revision=revision+2 WHERE id='task-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.entities SET revision=9007199254740992 WHERE id='task-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.tasks SET rule_id='rule-a',recurrence_kind='linked',occurrence_key='different-key',occurrence_index=0 WHERE id='task-instant'$q$,'23505');
SELECT pg_temp.expect_error($q$UPDATE next_private.tasks SET rule_id='rule-a',recurrence_kind='linked',occurrence_key='2028-01-31',occurrence_index=2 WHERE id='task-instant'$q$,'23505');
SELECT pg_temp.expect_error($q$DELETE FROM next_private.tasks WHERE id='task-a'$q$,'23514');
-- Durable metadata is independent of expiring history/feed.
DELETE FROM next_private.task_history;
DELETE FROM next_private.change_events;
SELECT pg_temp.require((SELECT protected FROM next_private.field_states WHERE task_id='task-a' AND field='title'),'history expiry preserves protection');
SELECT pg_temp.require((SELECT count(*)=1 FROM next_private.mutation_receipts),'receipt survives feed expiry');

-- In-window restoration keeps the same ID and advances its revision; early purge fails.
UPDATE next_private.entities SET revision=2,deleted_at=now(),purge_after=now()+interval '720 hours',updated_at=now() WHERE id='task-instant';
SELECT pg_temp.expect_error($q$UPDATE next_private.entities SET revision=3,purged_at=now() WHERE id='task-instant'$q$,'23514');
UPDATE next_private.entities SET revision=3,deleted_at=NULL,purge_after=NULL,updated_at=now() WHERE id='task-instant';
SELECT pg_temp.require((SELECT revision=3 AND deleted_at IS NULL FROM next_private.entities WHERE id='task-instant'),'in-window restore retains identity');

-- Test purge with a synthetic record older than 30*24h; no real data involved.
BEGIN;
INSERT INTO next_private.entities(workspace_id,id,entity_type,created_at,updated_at,deleted_at,purge_after)
 VALUES('workspace-a','trash-a','task',now()-interval '40 days',now()-interval '31 days',now()-interval '31 days',now()-interval '1 day');
INSERT INTO next_private.tasks(workspace_id,id,sort_key,title) VALUES('workspace-a','trash-a','z','Synthetic expired trash');
COMMIT;
SELECT pg_temp.expect_error($q$UPDATE next_private.entities SET deleted_at=NULL,purge_after=NULL,revision=2,updated_at=now() WHERE id='trash-a'$q$,'23514');
BEGIN;
DELETE FROM next_private.tasks WHERE id='trash-a';
UPDATE next_private.entities SET purged_at=now(),revision=2,updated_at=now() WHERE id='trash-a';
COMMIT;
SELECT pg_temp.require((SELECT purged_at IS NOT NULL AND revision=2 FROM next_private.entities WHERE id='trash-a'),'minimal marker survives purge');
SELECT pg_temp.expect_error($q$INSERT INTO next_private.tasks(workspace_id,id,sort_key,title) VALUES('workspace-a','trash-a','z','Resurrection')$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.entities SET purged_at=NULL,deleted_at=NULL,purge_after=NULL,revision=3 WHERE id='trash-a'$q$,'23514');
SELECT pg_temp.expect_error($q$INSERT INTO next_private.entities(workspace_id,id,entity_type) VALUES('workspace-a','trash-a','project')$q$,'23505');

-- Temporal storage round-trips independently of output/session date formatting.
SET DateStyle='German, DMY';
SET TIME ZONE 'Pacific/Honolulu';
SELECT pg_temp.require((SELECT due_date=make_date(2028,2,29) FROM next_private.tasks WHERE id='task-a'),'typed leap date');
SELECT pg_temp.require((SELECT due_at='2026-11-01T05:30:00Z'::timestamptz FROM next_private.tasks WHERE id='task-instant'),'instant under different timezone');
SELECT pg_temp.require((SELECT extract(epoch FROM end_at-start_at)=1800 FROM next_private.work_sessions WHERE id='session-a'),'fold session duration');
SELECT pg_temp.require((SELECT completed_at IS NULL AND status='completed' AND spent_seconds=0 FROM next_private.tasks WHERE id='task-legacy'),'historical unknown completion preserved');
SELECT pg_temp.require((SELECT time_zone_id IS NULL AND start_minute=90 AND local_date=make_date(2026,11,1) FROM next_private.work_sessions WHERE id='session-legacy'),'unresolved legacy time preserved');
SELECT pg_temp.require((SELECT anchor_day_of_month=31 AND anchor_local_date=make_date(2028,1,31) FROM next_private.recurrence_rules),'original recurrence anchor preserved');

-- Real PostgreSQL role and RLS behavior; fake Auth users are only interface fixtures.
SET ROLE next_gateway;
SELECT set_config('next.subject','',false),set_config('next.workspace','',false);
SELECT pg_temp.require((SELECT count(*)=0 FROM next_private.tasks),'missing context denied');
SELECT set_config('next.subject','11111111-1111-4111-8111-111111111111',false);
SELECT pg_temp.require((SELECT count(*)=1 FROM next_private.workspaces),'verified subject can bootstrap only its personal workspace');
SELECT pg_temp.require((SELECT count(*)=0 FROM next_private.tasks),'bootstrap does not grant domain access without workspace context');
SELECT set_config('next.workspace','workspace-a',false);
SELECT pg_temp.require((SELECT count(*)=4 FROM next_private.tasks),'owner sees own tasks only');
SELECT pg_temp.require((SELECT count(*)=0 FROM next_private.tasks WHERE id='task-b'),'owner cannot read other workspace');
SELECT pg_temp.expect_error($q$INSERT INTO next_private.entities(workspace_id,id,entity_type) VALUES('workspace-b','intruder','task')$q$,'42501');
SELECT pg_temp.expect_error($q$UPDATE next_private.mutation_receipts SET payload_sha256=repeat('0',64)$q$,'42501');
SELECT pg_temp.expect_error($q$DELETE FROM next_private.entities WHERE id='task-a'$q$,'42501');
SELECT set_config('next.workspace','workspace-b',false);
SELECT pg_temp.require((SELECT count(*)=0 FROM next_private.tasks),'forged workspace context cannot change subject ownership');
SELECT set_config('next.subject','22222222-2222-4222-8222-222222222222',false);
SELECT pg_temp.require((SELECT count(*)=1 FROM next_private.tasks),'second owner sees only own task');
RESET ROLE;
SELECT pg_temp.require(NOT pg_has_role('authenticated','next_gateway','MEMBER'),'browser role cannot become gateway');
SELECT pg_temp.require(NOT pg_has_role('anon','next_gateway','MEMBER'),'anonymous role cannot become gateway');
SELECT pg_temp.require(NOT EXISTS(SELECT FROM pg_roles WHERE rolname='next_gateway' AND (rolcanlogin OR rolbypassrls OR rolsuper)),'gateway does not bypass RLS');
SET ROLE authenticated;
SELECT pg_temp.expect_error('SELECT * FROM next_private.tasks','42501');
RESET ROLE;
SET ROLE anon;
SELECT pg_temp.expect_error('SELECT * FROM next_private.tasks','42501');
RESET ROLE;

-- Legacy hash-only previews cannot be committed until complete preparation exists.
SELECT pg_temp.expect_error($q$UPDATE next_private.import_sessions SET ready_to_commit=true WHERE id='import-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.import_sessions SET preview_payload='{"request":{}}' WHERE id='import-a'$q$,'23514');
-- A draft ID is deliberately absent from entities and committed import_mappings.
UPDATE next_private.import_sessions SET preview_payload='{"request":{"synthetic":"café 漢字 🧪","preservedNull":null,"ordered":[3,1,2]},"draftMappings":[{"sourceRecordId":"draft-record","entityId":"draft-task"}]}',ready_to_commit=true WHERE id='import-a';
SELECT pg_temp.require(NOT EXISTS(SELECT FROM next_private.entities WHERE id='draft-task'),'preview creates no domain entity');
SELECT pg_temp.require(NOT EXISTS(SELECT FROM next_private.import_mappings WHERE source_record_id='draft-record'),'draft does not create committed mapping');
SELECT pg_temp.expect_error($q$UPDATE next_private.import_sessions SET preview_payload=jsonb_set(preview_payload,'{request,synthetic}','"changed"') WHERE id='import-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.import_sessions SET preview_sha256=repeat('d',64) WHERE id='import-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.import_sessions SET manifest_sha256=repeat('d',64) WHERE id='import-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.import_sessions SET exceptions='[{"reason":"changed"}]' WHERE id='import-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.import_sessions SET expires_at=expires_at+interval '1 hour' WHERE id='import-a'$q$,'23514');
UPDATE next_private.import_sessions SET committed_at=now() WHERE id='import-a';
SELECT pg_temp.require((SELECT committed_at IS NOT NULL AND preview_payload->'request'->>'synthetic'='café 漢字 🧪' FROM next_private.import_sessions WHERE id='import-a'),'commit metadata preserves preparation');

UPDATE next_private.import_sessions SET preview_payload=NULL,ready_to_commit=false WHERE id='import-a';
SELECT pg_temp.require((SELECT preview_payload IS NULL AND NOT ready_to_commit AND preview_invalidated_at IS NOT NULL FROM next_private.import_sessions WHERE id='import-a'),'purge invalidates whole preview');
SELECT pg_temp.expect_error($q$UPDATE next_private.import_sessions SET preview_payload='{"request":{},"draftMappings":[]}' WHERE id='import-a'$q$,'23514');
SELECT pg_temp.expect_error($q$UPDATE next_private.import_sessions SET preview_invalidated_at=NULL WHERE id='import-a'$q$,'23514');

SELECT pg_temp.expect_error($q$UPDATE next_private.connections SET capabilities=ARRAY['read','read'] WHERE id='connection-a'$q$,'23514');
SELECT pg_temp.expect_error($q$DO $body$ BEGIN
  INSERT INTO next_private.entities(workspace_id,id,entity_type) VALUES('workspace-a','duplicate-client','connection');
  INSERT INTO next_private.connections(workspace_id,id,provider,client_id,capabilities)
  SELECT workspace_id,'duplicate-client',provider,client_id,capabilities FROM next_private.connections WHERE id='connection-a';
END $body$$q$,'23505');
SELECT pg_temp.require(NOT EXISTS(SELECT FROM next_private.entities WHERE id='duplicate-client'),'ambiguous active client rejected atomically');

-- Review regression: a gateway must not DELETE/reinsert a prepared or cleared
-- body while the final deferred entity/body check still sees one body.
BEGIN;
INSERT INTO next_private.entities(workspace_id,id,entity_type,created_at,updated_at,deleted_at,purge_after)
VALUES('workspace-a','import-replace-prepared','import_session',now()-interval '40 days',now()-interval '31 days',now()-interval '31 days',now()-interval '1 day');
INSERT INTO next_private.import_sessions(workspace_id,id,manifest_sha256,preview_sha256,source_container_id,ready_to_commit,expires_at,preview_payload)
VALUES('workspace-a','import-replace-prepared',repeat('a',64),repeat('b',64),'replacement-source',true,now()+interval '1 hour','{"request":{"original":"prepared"},"draftMappings":[]}');
COMMIT;
SET ROLE next_gateway;
SELECT set_config('next.subject','11111111-1111-4111-8111-111111111111',false),set_config('next.workspace','workspace-a',false);
SELECT pg_temp.require((SELECT count(*)=2 FROM next_private.import_sessions WHERE id IN ('import-replace-prepared','import-a')),'replacement regression has valid tenant visibility');
SELECT pg_temp.expect_error($q$DO $body$
DECLARE original next_private.import_sessions%ROWTYPE;
BEGIN
  SELECT * INTO STRICT original FROM next_private.import_sessions WHERE id='import-replace-prepared';
  DELETE FROM next_private.import_sessions WHERE id=original.id;
  INSERT INTO next_private.import_sessions(workspace_id,id,manifest_sha256,preview_sha256,source_container_id,ready_to_commit,expires_at,preview_payload)
  VALUES(original.workspace_id,original.id,original.manifest_sha256,original.preview_sha256,original.source_container_id,true,original.expires_at,'{"request":{"replacement":"forbidden"},"draftMappings":[]}');
END $body$$q$,'42501');
SELECT pg_temp.require((SELECT preview_payload->'request'->>'original'='prepared' AND ready_to_commit FROM next_private.import_sessions WHERE id='import-replace-prepared'),'failed prepared replacement retains exact preparation');
SELECT pg_temp.expect_error($q$DO $body$
DECLARE original next_private.import_sessions%ROWTYPE;
BEGIN
  SELECT * INTO STRICT original FROM next_private.import_sessions WHERE id='import-a';
  DELETE FROM next_private.import_sessions WHERE id=original.id;
  INSERT INTO next_private.import_sessions(workspace_id,id,manifest_sha256,preview_sha256,source_container_id,ready_to_commit,expires_at,preview_payload)
  VALUES(original.workspace_id,original.id,original.manifest_sha256,original.preview_sha256,original.source_container_id,true,original.expires_at,'{"request":{"restored":"forbidden"},"draftMappings":[]}');
END $body$$q$,'42501');
SELECT pg_temp.require((SELECT preview_payload IS NULL AND NOT ready_to_commit AND preview_invalidated_at IS NOT NULL FROM next_private.import_sessions WHERE id='import-a'),'failed cleared replacement cannot restore payload or readiness');
SELECT pg_temp.expect_error($q$UPDATE next_private.import_sessions SET id='moved-invalidated-preview' WHERE id='import-a'$q$,'23514');
UPDATE next_private.import_sessions SET preview_payload=NULL,ready_to_commit=false WHERE id='import-replace-prepared';
SELECT pg_temp.require((SELECT preview_payload IS NULL AND preview_invalidated_at IS NOT NULL AND NOT ready_to_commit FROM next_private.import_sessions WHERE id='import-replace-prepared'),'gateway still clears a whole prepared preview');
RESET ROLE;
-- Privileged physical purge still requires the existing permitted lifetime state.
BEGIN;
DELETE FROM next_private.import_sessions WHERE id='import-replace-prepared';
UPDATE next_private.entities SET purged_at=now(),revision=2,updated_at=now() WHERE id='import-replace-prepared';
COMMIT;
SELECT pg_temp.require((SELECT purged_at IS NOT NULL FROM next_private.entities WHERE id='import-replace-prepared') AND NOT EXISTS(SELECT FROM next_private.import_sessions WHERE id='import-replace-prepared'),'privileged purge leaves the lifetime tombstone');
