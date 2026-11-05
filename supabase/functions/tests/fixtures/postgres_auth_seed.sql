-- Synthetic disposable data only. Reset between test cases.
TRUNCATE next_private.accounts CASCADE;
DELETE FROM auth.sessions;
INSERT INTO auth.users(id) VALUES
 ('11111111-1111-4111-8111-111111111111'),
 ('22222222-2222-4222-8222-222222222222') ON CONFLICT DO NOTHING;
INSERT INTO auth.sessions(id,user_id,not_after,oauth_client_id) VALUES
 ('10000000-0000-4000-8000-000000000001','11111111-1111-4111-8111-111111111111',now()+interval '1 hour',NULL),
 ('10000000-0000-4000-8000-000000000002','22222222-2222-4222-8222-222222222222',now()+interval '1 hour',NULL),
 ('20000000-0000-4000-8000-000000000001','11111111-1111-4111-8111-111111111111',now()+interval '1 hour','cccccccc-cccc-4ccc-8ccc-cccccccccccc');
BEGIN;
INSERT INTO next_private.accounts(user_id) SELECT id FROM auth.users;
INSERT INTO next_private.workspaces(id,owner_user_id) VALUES
 ('workspace-a','11111111-1111-4111-8111-111111111111'),
 ('workspace-b','22222222-2222-4222-8222-222222222222');
INSERT INTO next_private.entities(workspace_id,id,entity_type) VALUES
 ('workspace-a','project-a','project'),('workspace-a','project-other','project'),
 ('workspace-b','project-b','project'),('workspace-a','task-a','task'),
 ('workspace-a','task-inbox','task'),('workspace-b','task-b','task'),
 ('workspace-a','session-a','work_session'),('workspace-a','connection-a','connection');
INSERT INTO next_private.projects(workspace_id,id,title) VALUES
 ('workspace-a','project-a','Synthetic A'),('workspace-a','project-other','Synthetic ungranted'),
 ('workspace-b','project-b','Synthetic B');
INSERT INTO next_private.tasks(workspace_id,id,project_id,sort_key,title) VALUES
 ('workspace-a','task-a','project-a','a','Synthetic A'),
 ('workspace-a','task-inbox',NULL,'b','Synthetic inbox'),
 ('workspace-b','task-b','project-b','a','Synthetic B');
INSERT INTO next_private.work_sessions(workspace_id,id,task_id,timing_kind,start_at,end_at,time_zone_id) VALUES
 ('workspace-a','session-a','task-a','resolved',now()-interval '1 hour',now(),'UTC');
INSERT INTO next_private.connections(workspace_id,id,provider,client_id,capabilities,include_inbox) VALUES
 ('workspace-a','connection-a','synthetic-uuid-provider','cccccccc-cccc-4ccc-8ccc-cccccccccccc',ARRAY['read','routine_write'],false);
INSERT INTO next_private.connection_projects(workspace_id,connection_id,project_id) VALUES
 ('workspace-a','connection-a','project-a');
COMMIT;
