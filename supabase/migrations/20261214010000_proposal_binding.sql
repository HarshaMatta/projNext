BEGIN;
-- Voluntary review may bind one matching proposal to its preparation seal.
-- The gateway cannot alter any other column or replace an existing binding.
CREATE FUNCTION next_private.check_proposal_binding() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
  IF OLD.proposal_id IS NOT NULL OR NEW.proposal_id IS NULL OR NOT EXISTS (
    SELECT FROM next_private.proposals q
    JOIN next_private.effect_plans p ON p.workspace_id=q.workspace_id AND p.id=q.plan_id
    WHERE q.workspace_id=OLD.workspace_id AND q.plan_id=OLD.plan_id AND q.id=NEW.proposal_id
      AND q.payload_sha256=OLD.payload_sha256 AND p.principal_id=OLD.principal_id
      AND q.status='pending' AND p.status='awaiting_review'
  ) THEN
    RAISE EXCEPTION 'invalid proposal binding' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION next_private.check_proposal_binding() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER bind_proposal_once BEFORE UPDATE OF proposal_id ON next_private.mutation_plan_seals
  FOR EACH ROW EXECUTE FUNCTION next_private.check_proposal_binding();
GRANT UPDATE(proposal_id) ON next_private.mutation_plan_seals TO next_gateway;
COMMIT;
