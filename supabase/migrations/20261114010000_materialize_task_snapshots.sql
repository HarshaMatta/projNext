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
GRANT SELECT, INSERT ON next_private.snapshot_task_records TO next_gateway;
