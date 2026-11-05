-- Forward migration. Provider-owned auth schema is never created/altered here.
BEGIN;
DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='next_auth_reader') THEN
    CREATE ROLE next_auth_reader NOLOGIN NOBYPASSRLS NOINHERIT;
  END IF;
  IF EXISTS (SELECT FROM pg_roles WHERE rolname='next_auth_reader' AND
    (rolcanlogin OR rolbypassrls OR rolsuper OR rolcreaterole OR rolcreatedb)) THEN
    RAISE EXCEPTION 'next_auth_reader must be an unprivileged NOLOGIN role';
  END IF;
  IF pg_has_role('anon','next_auth_reader','MEMBER') OR
     pg_has_role('authenticated','next_auth_reader','MEMBER') OR
     pg_has_role('next_gateway','next_auth_reader','MEMBER') THEN
    RAISE EXCEPTION 'application/client roles cannot become the Auth helper owner';
  END IF;
END $$;
-- The migration administrator can transfer ownership; the gateway gains no membership.
GRANT next_auth_reader TO CURRENT_USER WITH INHERIT FALSE, SET TRUE;
GRANT USAGE ON SCHEMA auth,next_private TO next_auth_reader;
GRANT SELECT(id,user_id,oauth_client_id,not_after),UPDATE(id) ON auth.sessions TO next_auth_reader;
-- SELECT FOR SHARE requires UPDATE privilege on at least one column.
-- This role cannot log in and no application role can assume it.
GRANT CREATE ON SCHEMA next_private TO next_auth_reader;
CREATE FUNCTION next_private.lock_auth_session(
  session_uuid uuid,verified_subject_uuid uuid,verified_client_text text
) RETURNS TABLE(id uuid,user_id uuid,oauth_client_id uuid,not_after timestamptz)
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path=pg_catalog
AS $$
  SELECT s.id,s.user_id,s.oauth_client_id,s.not_after
  FROM auth.sessions s
  WHERE s.id=session_uuid AND s.user_id=verified_subject_uuid
    AND s.oauth_client_id::text IS NOT DISTINCT FROM verified_client_text
    AND (s.not_after IS NULL OR s.not_after>clock_timestamp())
  FOR SHARE OF s
$$;
ALTER FUNCTION next_private.lock_auth_session(uuid,uuid,text) OWNER TO next_auth_reader;
REVOKE CREATE ON SCHEMA next_private FROM next_auth_reader;
REVOKE ALL ON FUNCTION next_private.lock_auth_session(uuid,uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION next_private.lock_auth_session(uuid,uuid,text) TO next_gateway;

-- An ambiguous client/owner binding is an error, never an arbitrary first row.
CREATE UNIQUE INDEX connections_one_active_client
  ON next_private.connections(workspace_id,client_id) WHERE status='active';

CREATE FUNCTION next_private.valid_capability_set(value text[]) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog
AS $$ SELECT cardinality(value)=(SELECT count(DISTINCT c) FROM unnest(value) c) $$;
ALTER TABLE next_private.connections ADD CONSTRAINT connection_capabilities_unique
  CHECK (next_private.valid_capability_set(capabilities));

CREATE FUNCTION next_private.lock_connection_association_parent() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog
AS $$
DECLARE parent record;
BEGIN
  -- Updates that move an association lock both parents in a consistent order.
  FOR parent IN
    SELECT DISTINCT x.ws,x.id FROM
      (VALUES (OLD.workspace_id,OLD.connection_id),(NEW.workspace_id,NEW.connection_id)) x(ws,id)
      WHERE x.ws IS NOT NULL AND x.id IS NOT NULL ORDER BY x.ws,x.id
  LOOP
    PERFORM 1 FROM next_private.connections c
      WHERE c.workspace_id=parent.ws AND c.id=parent.id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'connection association parent absent or inaccessible' USING ERRCODE='23503';
    END IF;
  END LOOP;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER lock_connection_parent BEFORE INSERT OR UPDATE OR DELETE
ON next_private.connection_projects FOR EACH ROW
EXECUTE FUNCTION next_private.lock_connection_association_parent();
REVOKE ALL ON FUNCTION next_private.valid_capability_set(text[]),
  next_private.lock_connection_association_parent() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION next_private.valid_capability_set(text[]),
  next_private.lock_connection_association_parent() TO next_gateway;
COMMIT;
