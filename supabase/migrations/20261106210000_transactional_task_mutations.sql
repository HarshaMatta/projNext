BEGIN;
-- Seals are principal-bound. Existing plans cannot acquire a guessed identity.
ALTER TABLE next_private.effect_plans ADD COLUMN principal_id next_private.actor_id,
  ADD COLUMN prepared_grant_version next_private.safe_counter;
UPDATE next_private.effect_plans SET status='invalidated'
  WHERE principal_id IS NULL AND status IN ('prepared','awaiting_review');
SET CONSTRAINTS ALL IMMEDIATE;

-- Draft create targets do not exist until approval. Preparing a plan must not
-- reserve live task identities or create orphan entity bodies.
ALTER TABLE next_private.plan_targets DROP CONSTRAINT plan_targets_workspace_id_target_id_fkey;

CREATE FUNCTION next_private.preserve_effect_plan_seal() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
  IF (NEW.workspace_id,NEW.id,NEW.principal_id,NEW.prepared_grant_version,
      NEW.payload_sha256,NEW.origin,NEW.connection_id,NEW.run_id,
      NEW.requires_review,NEW.review_reasons) IS DISTINCT FROM
     (OLD.workspace_id,OLD.id,OLD.principal_id,OLD.prepared_grant_version,
      OLD.payload_sha256,OLD.origin,OLD.connection_id,OLD.run_id,
      OLD.requires_review,OLD.review_reasons) OR
     (NEW.effects IS DISTINCT FROM OLD.effects AND
      NOT (NEW.status='purged' AND NEW.effects='[]'::jsonb)) THEN
    RAISE EXCEPTION 'effect plan seal is immutable' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER immutable_effect_plan_seal BEFORE UPDATE ON next_private.effect_plans
  FOR EACH ROW EXECUTE FUNCTION next_private.preserve_effect_plan_seal();

-- Minimal lifetime mappings survive plan content purge and change-feed expiry.
CREATE TABLE next_private.plan_effect_receipts (
  workspace_id next_private.entity_id NOT NULL,
  plan_id next_private.entity_id NOT NULL,
  ordinal integer NOT NULL CHECK (ordinal BETWEEN 0 AND 100),
  principal_id next_private.actor_id NOT NULL,
  mutation_id next_private.entity_id NOT NULL,
  PRIMARY KEY (workspace_id,plan_id,ordinal),
  FOREIGN KEY (workspace_id,plan_id) REFERENCES next_private.entities(workspace_id,id),
  FOREIGN KEY (workspace_id,principal_id,mutation_id)
    REFERENCES next_private.mutation_receipts(workspace_id,principal_id,mutation_id)
);
CREATE TABLE next_private.mutation_receipt_scopes (
  workspace_id next_private.entity_id NOT NULL,
  principal_id next_private.actor_id NOT NULL,
  mutation_id next_private.entity_id NOT NULL,
  project_id next_private.entity_id,
  scope_key text GENERATED ALWAYS AS (CASE WHEN project_id IS NULL THEN 'inbox' ELSE 'project:'||project_id END) STORED,
  PRIMARY KEY (workspace_id,principal_id,mutation_id,scope_key),
  FOREIGN KEY (workspace_id,principal_id,mutation_id)
    REFERENCES next_private.mutation_receipts(workspace_id,principal_id,mutation_id),
  FOREIGN KEY (workspace_id,project_id) REFERENCES next_private.entities(workspace_id,id)
);
DO $$
DECLARE name text;
BEGIN
  FOREACH name IN ARRAY ARRAY['plan_effect_receipts','mutation_receipt_scopes'] LOOP
    EXECUTE format('ALTER TABLE next_private.%I ENABLE ROW LEVEL SECURITY',name);
    EXECUTE format('ALTER TABLE next_private.%I FORCE ROW LEVEL SECURITY',name);
    EXECUTE format('CREATE POLICY tenant_context ON next_private.%I TO next_gateway USING
      (workspace_id=next_private.current_workspace() AND EXISTS
        (SELECT FROM next_private.workspaces w WHERE w.id=workspace_id AND w.owner_user_id=next_private.current_subject()))
      WITH CHECK (workspace_id=next_private.current_workspace() AND EXISTS
        (SELECT FROM next_private.workspaces w WHERE w.id=workspace_id AND w.owner_user_id=next_private.current_subject()))',name);
    EXECUTE format('GRANT SELECT,INSERT ON next_private.%I TO next_gateway',name);
    EXECUTE format('REVOKE ALL ON next_private.%I FROM PUBLIC,anon,authenticated',name);
  END LOOP;
END $$;
REVOKE ALL ON FUNCTION next_private.preserve_effect_plan_seal() FROM PUBLIC,anon,authenticated;
GRANT DELETE ON next_private.entity_project_scopes TO next_gateway;
COMMIT;
