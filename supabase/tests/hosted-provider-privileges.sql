-- Disposable compatibility model of the inspected hosted privilege boundary.
-- Execute only in the local synthetic harness, never against a hosted project.
CREATE ROLE postgres LOGIN NOSUPERUSER CREATEDB CREATEROLE INHERIT BYPASSRLS;
CREATE ROLE supabase_admin NOLOGIN SUPERUSER;
CREATE ROLE supabase_auth_admin NOLOGIN NOSUPERUSER CREATEROLE NOINHERIT NOBYPASSRLS;
CREATE ROLE service_role NOLOGIN BYPASSRLS;
ALTER DATABASE postgres OWNER TO postgres;
ALTER SCHEMA auth OWNER TO supabase_admin;
ALTER TABLE auth.users OWNER TO supabase_auth_admin;
ALTER TABLE auth.sessions OWNER TO supabase_auth_admin;
GRANT USAGE,CREATE ON SCHEMA auth TO supabase_auth_admin;
GRANT USAGE ON SCHEMA auth TO postgres;
GRANT SELECT ON auth.users,auth.sessions TO postgres WITH GRANT OPTION;
GRANT UPDATE ON auth.sessions TO postgres;
GRANT REFERENCES(id) ON auth.users TO postgres;
