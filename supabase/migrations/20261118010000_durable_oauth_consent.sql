-- Additive application-only upgrade. No provider-owned schema or privileges change.
BEGIN;
CREATE TABLE next_private.oauth_consents (
  authorization_id text PRIMARY KEY CHECK (length(authorization_id) BETWEEN 1 AND 2048),
  owner_user_id uuid NOT NULL REFERENCES next_private.accounts(user_id),
  owner_session_id uuid NOT NULL,
  workspace_id text NOT NULL REFERENCES next_private.workspaces(id),
  client_id text NOT NULL,
  client_name text NOT NULL,
  redirect_uri text NOT NULL,
  scopes text[] NOT NULL,
  nonce uuid NOT NULL UNIQUE,
  expires_at timestamptz NOT NULL,
  state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending','approving','consumed','denied','indeterminate')),
  mutation_id text,
  connection_id text,
  payload_sha256 text,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK ((mutation_id IS NULL AND connection_id IS NULL AND payload_sha256 IS NULL) OR
    (mutation_id IS NOT NULL AND connection_id IS NOT NULL AND payload_sha256 ~ '^[a-f0-9]{64}$'))
);
ALTER TABLE next_private.oauth_consents ENABLE ROW LEVEL SECURITY;
ALTER TABLE next_private.oauth_consents FORCE ROW LEVEL SECURITY;
CREATE POLICY bound_owner_consent ON next_private.oauth_consents TO next_gateway
  USING (owner_user_id::text=current_setting('next.subject',true)
    AND workspace_id=current_setting('next.workspace',true))
  WITH CHECK (owner_user_id::text=current_setting('next.subject',true)
    AND workspace_id=current_setting('next.workspace',true));
REVOKE ALL ON next_private.oauth_consents FROM PUBLIC,anon,authenticated;
GRANT SELECT,INSERT,UPDATE ON next_private.oauth_consents TO next_gateway;
COMMIT;
