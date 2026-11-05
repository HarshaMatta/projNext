-- Compatibility interface fixture only, NOT Supabase Auth or an OAuth experiment.
-- Baseline: supabase/auth v2.197.0 internal/models/sessions.go (Session fields)
-- https://github.com/supabase/auth/blob/v2.197.0/internal/models/sessions.go
-- Selected columns deliberately exclude refresh tokens, IPs and user-agent data.
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE TABLE auth.sessions(
  id uuid PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  oauth_client_id uuid,
  not_after timestamptz
);
INSERT INTO auth.users VALUES
 ('11111111-1111-4111-8111-111111111111'),
 ('22222222-2222-4222-8222-222222222222');

-- Provider v2.197.0 migration 20240612123726_enable_rls_update_grants.up.sql:
-- https://github.com/supabase/auth/blob/v2.197.0/migrations/20240612123726_enable_rls_update_grants.up.sql
-- Default-deny RLS is part of the real interface; column GRANTs alone do not admit rows.
ALTER TABLE auth.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE auth.sessions ENABLE ROW LEVEL SECURITY;
