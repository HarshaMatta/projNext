-- Forward-only correction; foundation and provider-owned Auth schema stay intact.
BEGIN;
CREATE OR REPLACE FUNCTION next_private.lock_connection_association_parent() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog
AS $$
DECLARE parent record;
BEGIN
  -- A row DELETE/UPDATE has already locked its child before this trigger runs.
  -- Never wait on a parent while holding that child: fail closed with 55P03.
  -- Canonical grant replacement locks the parent FIRST, so this is reentrant.
  FOR parent IN
    SELECT DISTINCT x.ws,x.id FROM
      (VALUES (OLD.workspace_id,OLD.connection_id),(NEW.workspace_id,NEW.connection_id)) x(ws,id)
      WHERE x.ws IS NOT NULL AND x.id IS NOT NULL ORDER BY x.ws,x.id
  LOOP
    PERFORM 1 FROM next_private.connections c
      WHERE c.workspace_id=parent.ws AND c.id=parent.id FOR UPDATE NOWAIT;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'connection association parent absent or inaccessible' USING ERRCODE='23503';
    END IF;
  END LOOP;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END $$;

-- Draft IDs must not reference entities: preparing a preview creates no live tasks.
-- Full frozen LegacyImportRequest validation belongs to the import service.
ALTER TABLE next_private.import_sessions ADD COLUMN preview_payload jsonb,
  ADD COLUMN preview_invalidated_at next_private.instant;
COMMENT ON COLUMN next_private.import_sessions.preview_payload IS
  'Immutable {request: frozen LegacyImportRequest, draftMappings: [{sourceRecordId, entityId}]} preparation; purge-scoped content, never a receipt';
-- Earlier previews lack the material needed for an exact commit and fail closed.
UPDATE next_private.import_sessions SET ready_to_commit=false WHERE preview_payload IS NULL;
-- Flush deferred entity/body checks before ALTER on a populated upgraded table.
SET CONSTRAINTS ALL IMMEDIATE;
ALTER TABLE next_private.import_sessions ADD CONSTRAINT import_preview_payload_shape CHECK (
  preview_payload IS NULL OR (
    jsonb_typeof(preview_payload)='object' AND
    jsonb_typeof(preview_payload->'request')='object' AND
    jsonb_typeof(preview_payload->'draftMappings')='array'
  ) IS TRUE
), ADD CONSTRAINT import_preview_ready_requires_payload CHECK (
  NOT ready_to_commit OR preview_payload IS NOT NULL
), ADD CONSTRAINT invalidated_preview_has_no_payload CHECK (
  preview_invalidated_at IS NULL OR (preview_payload IS NULL AND NOT ready_to_commit)
);
CREATE FUNCTION next_private.preserve_import_preparation() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog
AS $$
BEGIN
  IF NEW.preview_invalidated_at IS DISTINCT FROM OLD.preview_invalidated_at THEN
    RAISE EXCEPTION 'preview invalidation marker is server managed' USING ERRCODE='23514';
  END IF;
  IF OLD.preview_invalidated_at IS NOT NULL AND NEW.preview_payload IS NOT NULL THEN
    RAISE EXCEPTION 'invalidated preview cannot be restored' USING ERRCODE='23514';
  END IF;
  IF OLD.preview_payload IS NOT NULL THEN
    IF ROW(NEW.workspace_id,NEW.id,NEW.manifest_sha256,NEW.preview_sha256,NEW.source_container_id,NEW.exceptions,NEW.expires_at)
       IS DISTINCT FROM
       ROW(OLD.workspace_id,OLD.id,OLD.manifest_sha256,OLD.preview_sha256,OLD.source_container_id,OLD.exceptions,OLD.expires_at) THEN
      RAISE EXCEPTION 'prepared import metadata is immutable' USING ERRCODE='23514';
    END IF;
    IF NEW.preview_payload IS NULL AND NOT NEW.ready_to_commit THEN
      -- Expiry or purge may erase the entire shared blob, never rewrite it.
      NEW.preview_invalidated_at := clock_timestamp();
    ELSIF NEW.preview_payload IS DISTINCT FROM OLD.preview_payload OR
          NEW.ready_to_commit IS DISTINCT FROM OLD.ready_to_commit THEN
      RAISE EXCEPTION 'prepared import preview is immutable' USING ERRCODE='23514';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER immutable_import_preparation BEFORE UPDATE ON next_private.import_sessions
FOR EACH ROW EXECUTE FUNCTION next_private.preserve_import_preparation();
REVOKE ALL ON FUNCTION next_private.preserve_import_preparation() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION next_private.preserve_import_preparation() TO next_gateway;
COMMIT;
