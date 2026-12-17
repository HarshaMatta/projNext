BEGIN;
-- Tracks projects created by an authorized assistant connection for explicit opt-in management.
CREATE TABLE next_private.assistant_projects (
  workspace_id next_private.entity_id NOT NULL,
  project_id next_private.entity_id NOT NULL,
  connection_id next_private.entity_id NOT NULL,
  PRIMARY KEY (workspace_id, project_id),
  FOREIGN KEY (workspace_id, project_id) REFERENCES next_private.projects(workspace_id, id) ON DELETE CASCADE,
  FOREIGN KEY (workspace_id, connection_id) REFERENCES next_private.connections(workspace_id, id) ON DELETE CASCADE
);
CREATE INDEX assistant_projects_connection ON next_private.assistant_projects(workspace_id, connection_id);
ALTER TABLE next_private.assistant_projects ENABLE ROW LEVEL SECURITY;
ALTER TABLE next_private.assistant_projects FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_context ON next_private.assistant_projects TO next_gateway
  USING (workspace_id = next_private.current_workspace())
  WITH CHECK (workspace_id = next_private.current_workspace());
REVOKE ALL ON next_private.assistant_projects FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, DELETE ON next_private.assistant_projects TO next_gateway;
COMMIT;
