-- Forward correction for reviewed DELETE/reinsert preview resurrection.
BEGIN;
-- Clearing the whole preview remains an ordinary gateway UPDATE. Physical body
-- deletion is reserved for a separately privileged purge transaction that also
-- marks the lifetime entity purged under the existing deferred constraints.
REVOKE DELETE ON next_private.import_sessions FROM next_gateway;

-- A cleared body's primary key must not be moved aside to permit reinsertion
-- under its original lifetime identity. Apply to every state, including NULL blobs.
CREATE FUNCTION next_private.preserve_import_identity() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog
AS $$
BEGIN
  IF ROW(NEW.workspace_id,NEW.id) IS DISTINCT FROM ROW(OLD.workspace_id,OLD.id) THEN
    RAISE EXCEPTION 'import preview identity is immutable' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER immutable_import_identity BEFORE UPDATE ON next_private.import_sessions
FOR EACH ROW EXECUTE FUNCTION next_private.preserve_import_identity();
REVOKE ALL ON FUNCTION next_private.preserve_import_identity() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION next_private.preserve_import_identity() TO next_gateway;
COMMIT;
