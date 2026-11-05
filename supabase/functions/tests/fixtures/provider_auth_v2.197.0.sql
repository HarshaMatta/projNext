-- Minimal metadata compatibility fixture for supabase/auth v2.197.0.
-- Not a running Supabase Auth service or OAuth/Apple/provider verification.
-- Only provider columns read by lock_auth_session are reproduced.
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE TABLE auth.sessions (
  id uuid PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  not_after timestamptz,
  oauth_client_id uuid
);
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;

-- Provider default-deny from Auth v2.197.0 migration
-- https://github.com/supabase/auth/blob/v2.197.0/migrations/20240612123726_enable_rls_update_grants.up.sql
ALTER TABLE auth.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE auth.sessions ENABLE ROW LEVEL SECURITY;
