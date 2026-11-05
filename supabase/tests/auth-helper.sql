-- Test-only provider compatibility scenarios. This is NOT a product migration.
CREATE FUNCTION pg_temp.check_auth(ok boolean,message text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'auth assertion failed: %',message; END IF; END $$;
INSERT INTO auth.sessions(id,user_id,oauth_client_id,not_after) VALUES
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111',NULL,now()+interval '1 hour'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','11111111-1111-4111-8111-111111111111','cccccccc-cccc-4ccc-8ccc-cccccccccccc',now()+interval '1 hour'),
 ('dddddddd-dddd-4ddd-8ddd-dddddddddddd','11111111-1111-4111-8111-111111111111',NULL,now()-interval '1 hour');
SET ROLE next_gateway;
SELECT pg_temp.check_auth((SELECT count(*)=0 FROM next_private.lock_auth_session('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111',NULL)),'provider default-deny fails closed');
RESET ROLE;
-- Explicit TEST FIXTURE policy only. A real provider configuration requires a
-- separate reviewed provisioning decision; production migrations never add it.
CREATE POLICY next_test_session_reader ON auth.sessions FOR SELECT TO next_auth_reader USING (true);
CREATE POLICY next_test_session_locker ON auth.sessions FOR UPDATE TO next_auth_reader USING (true) WITH CHECK (false);
SET ROLE next_gateway;
SELECT pg_temp.check_auth((SELECT count(*)=1 FROM next_private.lock_auth_session('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111',NULL)),'configured owner session admitted');
SELECT pg_temp.check_auth((SELECT count(*)=0 FROM next_private.lock_auth_session('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','22222222-2222-4222-8222-222222222222',NULL)),'different verified subject denied');
SELECT pg_temp.check_auth((SELECT count(*)=0 FROM next_private.lock_auth_session('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','11111111-1111-4111-8111-111111111111',NULL)),'wrong verified client denied');
SELECT pg_temp.check_auth((SELECT count(*)=1 FROM next_private.lock_auth_session('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','11111111-1111-4111-8111-111111111111','cccccccc-cccc-4ccc-8ccc-cccccccccccc')),'configured connector session admitted');
SELECT pg_temp.check_auth((SELECT count(*)=0 FROM next_private.lock_auth_session('dddddddd-dddd-4ddd-8ddd-dddddddddddd','11111111-1111-4111-8111-111111111111',NULL)),'expired session denied');
RESET ROLE;
SELECT pg_temp.check_auth(NOT pg_has_role('next_gateway','next_auth_reader','MEMBER'),'gateway cannot assume helper owner');
SELECT pg_temp.check_auth(NOT EXISTS(SELECT FROM pg_roles WHERE rolname='next_auth_reader' AND (rolcanlogin OR rolbypassrls OR rolsuper)),'helper owner remains unprivileged');
SELECT pg_temp.check_auth(NOT has_table_privilege('next_gateway','auth.sessions','SELECT'),'gateway has no direct auth session SELECT');
SELECT pg_temp.check_auth(NOT has_column_privilege('next_auth_reader','auth.sessions','user_id','UPDATE'),'helper owner cannot update user_id');
SELECT pg_temp.check_auth(NOT has_function_privilege('anon','next_private.lock_auth_session(uuid,uuid,text)','EXECUTE') AND NOT has_function_privilege('authenticated','next_private.lock_auth_session(uuid,uuid,text)','EXECUTE'),'browser roles cannot execute helper');

SET ROLE next_auth_reader;
DO $$
BEGIN
  BEGIN
    UPDATE auth.sessions SET id=id WHERE id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  EXCEPTION WHEN insufficient_privilege THEN RETURN;
  END;
  RAISE EXCEPTION 'reader changed a session row';
END $$;
RESET ROLE;
SELECT pg_temp.check_auth((SELECT count(*)=3 FROM auth.sessions),'RLS locker cannot change session data');
