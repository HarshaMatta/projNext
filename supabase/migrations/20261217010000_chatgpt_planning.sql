BEGIN;
-- Separate from CRUD grants. A change in the underlying grant invalidates this consent.
CREATE TABLE next_private.planning_access (
 workspace_id next_private.entity_id NOT NULL,
 connection_id next_private.entity_id NOT NULL,
 grant_version next_private.safe_counter NOT NULL,
 version bigint NOT NULL CHECK(version > 0),
 settings jsonb NOT NULL,
 PRIMARY KEY(workspace_id,connection_id),
 FOREIGN KEY(workspace_id,connection_id) REFERENCES next_private.connections(workspace_id,id) ON DELETE CASCADE
);
ALTER TABLE next_private.planning_access ENABLE ROW LEVEL SECURITY;
ALTER TABLE next_private.planning_access FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_context ON next_private.planning_access TO next_gateway
 USING (workspace_id=next_private.current_workspace())
 WITH CHECK (workspace_id=next_private.current_workspace());
REVOKE ALL ON next_private.planning_access FROM PUBLIC,anon,authenticated;
GRANT SELECT,INSERT,UPDATE ON next_private.planning_access TO next_gateway;
COMMIT;
