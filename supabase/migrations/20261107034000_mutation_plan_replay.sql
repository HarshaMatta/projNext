BEGIN;
-- Metadata-only seals remain after effect/proposal plaintext bodies are purged.
CREATE TABLE next_private.mutation_plan_seals (
  workspace_id next_private.entity_id NOT NULL,
  plan_id next_private.entity_id NOT NULL,
  principal_id next_private.actor_id NOT NULL,
  payload_sha256 next_private.sha256 NOT NULL,
  origin text NOT NULL CHECK (origin IN ('owner','connector','scheduled_run')),
  connection_id next_private.entity_id,
  run_id next_private.entity_id,
  prepared_grant_version next_private.safe_counter,
  requires_review boolean NOT NULL,
  review_reasons text[] NOT NULL,
  proposal_id next_private.entity_id,
  PRIMARY KEY (workspace_id,plan_id),
  UNIQUE (workspace_id,plan_id,principal_id),
  UNIQUE (workspace_id,proposal_id),
  FOREIGN KEY (workspace_id,plan_id) REFERENCES next_private.entities(workspace_id,id),
  FOREIGN KEY (workspace_id,proposal_id) REFERENCES next_private.entities(workspace_id,id),
  FOREIGN KEY (workspace_id,connection_id) REFERENCES next_private.entities(workspace_id,id),
  FOREIGN KEY (workspace_id,run_id) REFERENCES next_private.entities(workspace_id,id)
);
CREATE TABLE next_private.plan_operation_bindings (
  workspace_id next_private.entity_id NOT NULL,
  principal_id next_private.actor_id NOT NULL,
  mutation_id next_private.entity_id NOT NULL,
  plan_id next_private.entity_id NOT NULL,
  ordinal integer NOT NULL CHECK (ordinal BETWEEN 0 AND 99),
  payload_sha256 next_private.sha256 NOT NULL,
  child_mutation_id next_private.entity_id NOT NULL,
  PRIMARY KEY (workspace_id,principal_id,mutation_id),
  UNIQUE (workspace_id,plan_id,ordinal),
  UNIQUE (workspace_id,principal_id,child_mutation_id),
  CHECK (mutation_id<>child_mutation_id),
  FOREIGN KEY (workspace_id,plan_id,principal_id)
    REFERENCES next_private.mutation_plan_seals(workspace_id,plan_id,principal_id)
);

-- Preserve trustworthy existing seal metadata. Older prepared groups have no
-- operation reservations and cannot be approved through the new boundary.
INSERT INTO next_private.mutation_plan_seals
  (workspace_id,plan_id,principal_id,payload_sha256,origin,connection_id,run_id,
   prepared_grant_version,requires_review,review_reasons,proposal_id)
SELECT p.workspace_id,p.id,p.principal_id,p.payload_sha256,p.origin,p.connection_id,p.run_id,
  p.prepared_grant_version,p.requires_review,p.review_reasons,
  (SELECT q.id FROM next_private.proposals q WHERE q.workspace_id=p.workspace_id AND q.plan_id=p.id ORDER BY q.id LIMIT 1)
FROM next_private.effect_plans p WHERE p.principal_id IS NOT NULL;
UPDATE next_private.effect_plans SET status='invalidated' WHERE status IN ('prepared','awaiting_review');

DO $$
DECLARE name text;
BEGIN
  FOREACH name IN ARRAY ARRAY['mutation_plan_seals','plan_operation_bindings'] LOOP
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
COMMIT;
