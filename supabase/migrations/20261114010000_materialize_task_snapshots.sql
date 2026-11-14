BEGIN;

ALTER TABLE next_private.snapshot_leases
  ADD COLUMN tasks_materialized boolean NOT NULL DEFAULT false;

CREATE TABLE next_private.snapshot_task_records (
  workspace_id next_private.entity_id NOT NULL,
  snapshot_id next_private.entity_id NOT NULL,
  entity_id next_private.entity_id NOT NULL,
  record jsonb NOT NULL,
  PRIMARY KEY (workspace_id, snapshot_id, entity_id),
  FOREIGN KEY (workspace_id, snapshot_id)
    REFERENCES next_private.snapshot_leases(workspace_id, id) ON DELETE CASCADE
);
ALTER TABLE next_private.snapshot_task_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE next_private.snapshot_task_records FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_context ON next_private.snapshot_task_records TO next_gateway
  USING (workspace_id = next_private.current_workspace() AND EXISTS (
    SELECT FROM next_private.workspaces w WHERE w.id = workspace_id AND w.owner_user_id = next_private.current_subject()
  ));

GRANT SELECT, INSERT ON next_private.snapshot_task_records TO next_gateway;

COMMIT;
