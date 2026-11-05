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
