-- Disabled until a reviewed dedicated client mapping AND Auth hook configuration are installed.
-- No provider tables, native audiences, provider scopes or runtime grants are modified.
BEGIN;
CREATE TABLE next_private.oauth_client_audiences (
  client_id uuid PRIMARY KEY,
  audience text NOT NULL CHECK (audience ~ '^https://[^[:space:]]+/v2/mcp$' AND length(audience)<=2048)
);
ALTER TABLE next_private.oauth_client_audiences ENABLE ROW LEVEL SECURITY;
ALTER TABLE next_private.oauth_client_audiences FORCE ROW LEVEL SECURITY;
REVOKE ALL ON next_private.oauth_client_audiences FROM PUBLIC,anon,authenticated,next_gateway;
CREATE FUNCTION next_private.mcp_access_token_hook(event jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $$
DECLARE claims jsonb; client_text text; target text;
BEGIN
  claims := event->'claims';
  IF jsonb_typeof(claims) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid hook claims'; END IF;
  client_text := claims->>'client_id';
  IF client_text IS NULL THEN RETURN event; END IF;
  IF client_text !~* '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' THEN RETURN event; END IF;
  SELECT audience INTO target FROM next_private.oauth_client_audiences WHERE client_id=client_text::uuid;
  IF target IS NOT NULL THEN claims := jsonb_set(claims,'{aud}',to_jsonb(target)); END IF;
  RETURN jsonb_set(event,'{claims}',claims);
END $$;
REVOKE ALL ON FUNCTION next_private.mcp_access_token_hook(jsonb) FROM PUBLIC,anon,authenticated,next_gateway;
-- The canonical local fixture may lack this managed role. Such installations stay disabled.
DO $$ BEGIN
  IF to_regrole('supabase_auth_admin') IS NOT NULL THEN
    GRANT USAGE ON SCHEMA next_private TO supabase_auth_admin;
    GRANT SELECT ON next_private.oauth_client_audiences TO supabase_auth_admin;
    GRANT EXECUTE ON FUNCTION next_private.mcp_access_token_hook(jsonb) TO supabase_auth_admin;
    CREATE POLICY auth_hook_mapping ON next_private.oauth_client_audiences FOR SELECT TO supabase_auth_admin USING(true);
  END IF;
  IF to_regrole('service_role') IS NOT NULL THEN
    REVOKE ALL ON next_private.oauth_client_audiences FROM service_role;
    REVOKE ALL ON FUNCTION next_private.mcp_access_token_hook(jsonb) FROM service_role;
  END IF;
END $$;
COMMIT;
