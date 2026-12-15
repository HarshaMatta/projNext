BEGIN;
-- Planning fields share the parent entity's identity and revision.
CREATE TABLE next_private.project_planning (
  workspace_id next_private.entity_id NOT NULL,
  entity_id next_private.entity_id NOT NULL,
  entity_type text NOT NULL CHECK (entity_type IN ('task','project')),
  task_id next_private.entity_id GENERATED ALWAYS AS (CASE WHEN entity_type='task' THEN entity_id END) STORED,
  project_id next_private.entity_id GENERATED ALWAYS AS (CASE WHEN entity_type='project' THEN entity_id END) STORED,
  start_date date CHECK (start_date BETWEEN DATE '0001-01-01' AND DATE '9999-12-31'),
  target_date date CHECK (target_date BETWEEN DATE '0001-01-01' AND DATE '9999-12-31'),
  work_state text CHECK (work_state IN ('backlog','todo','in_progress','completed')),
  remaining_seconds bigint CHECK (remaining_seconds BETWEEN 0 AND 9007199254740991),
  credit_seconds bigint CHECK (credit_seconds BETWEEN 0 AND 9007199254740991),
  credit_basis text CHECK (credit_basis IN ('none','unknown','historical','estimate','manual')),
  PRIMARY KEY (workspace_id,entity_id),
  FOREIGN KEY (workspace_id,task_id) REFERENCES next_private.tasks(workspace_id,id) ON DELETE CASCADE,
  FOREIGN KEY (workspace_id,project_id) REFERENCES next_private.projects(workspace_id,id) ON DELETE CASCADE,
  CHECK (start_date <= target_date),
  CHECK (
    (entity_type='task' AND start_date IS NULL AND target_date IS NULL AND work_state IS NOT NULL AND credit_basis IS NOT NULL
      AND (credit_seconds IS NULL)=(credit_basis IN ('none','unknown'))
      AND (work_state<>'completed' OR credit_basis<>'none'))
    OR (entity_type='project' AND work_state IS NULL AND remaining_seconds IS NULL AND credit_seconds IS NULL AND credit_basis IS NULL)
  )
);
CREATE INDEX project_planning_task ON next_private.project_planning(workspace_id,task_id) WHERE task_id IS NOT NULL;
CREATE INDEX project_planning_project ON next_private.project_planning(workspace_id,project_id) WHERE project_id IS NOT NULL;

INSERT INTO next_private.project_planning(workspace_id,entity_id,entity_type)
SELECT workspace_id,id,'project' FROM next_private.projects;
INSERT INTO next_private.project_planning(workspace_id,entity_id,entity_type,work_state,remaining_seconds,credit_seconds,credit_basis)
SELECT workspace_id,id,'task',CASE status WHEN 'completed' THEN 'completed' ELSE 'todo' END,estimate_seconds,
  CASE WHEN status='completed' THEN estimate_seconds END,
  CASE WHEN status<>'completed' THEN 'none' WHEN estimate_seconds IS NULL THEN 'unknown' ELSE 'historical' END
FROM next_private.tasks;

ALTER TABLE next_private.project_planning ENABLE ROW LEVEL SECURITY;
ALTER TABLE next_private.project_planning FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_context ON next_private.project_planning TO next_gateway
  USING (workspace_id=next_private.current_workspace())
  WITH CHECK (workspace_id=next_private.current_workspace());
GRANT SELECT,INSERT,UPDATE ON next_private.project_planning TO next_gateway;

CREATE FUNCTION next_private.initialize_project_planning() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
  INSERT INTO next_private.project_planning(workspace_id,entity_id,entity_type)
    VALUES(NEW.workspace_id,NEW.id,'project') ON CONFLICT DO NOTHING;
  RETURN NEW;
END $$;
CREATE TRIGGER initialize_project_planning AFTER INSERT ON next_private.projects
  FOR EACH ROW EXECUTE FUNCTION next_private.initialize_project_planning();

CREATE FUNCTION next_private.track_task_effort() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
  IF TG_OP='INSERT' THEN
    INSERT INTO next_private.project_planning(workspace_id,entity_id,entity_type,work_state,remaining_seconds,credit_seconds,credit_basis)
    VALUES(NEW.workspace_id,NEW.id,'task',CASE NEW.status WHEN 'completed' THEN 'completed' ELSE 'todo' END,
      NEW.estimate_seconds,CASE WHEN NEW.status='completed' THEN NEW.estimate_seconds END,
      CASE WHEN NEW.status<>'completed' THEN 'none' WHEN NEW.estimate_seconds IS NULL THEN 'unknown' ELSE 'estimate' END)
    ON CONFLICT DO NOTHING;
  ELSIF (OLD.status,OLD.estimate_seconds) IS DISTINCT FROM (NEW.status,NEW.estimate_seconds) THEN
    UPDATE next_private.project_planning SET
      work_state=CASE WHEN NEW.status='completed' THEN 'completed' WHEN OLD.status='completed' THEN 'todo' ELSE work_state END,
      remaining_seconds=CASE WHEN remaining_seconds IS NOT DISTINCT FROM OLD.estimate_seconds THEN NEW.estimate_seconds ELSE remaining_seconds END,
      credit_seconds=CASE WHEN NEW.status='completed' AND credit_basis='none' THEN NEW.estimate_seconds ELSE credit_seconds END,
      credit_basis=CASE WHEN NEW.status='completed' AND credit_basis='none'
        THEN CASE WHEN NEW.estimate_seconds IS NULL THEN 'unknown' ELSE 'estimate' END ELSE credit_basis END
    WHERE workspace_id=NEW.workspace_id AND entity_id=NEW.id;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER track_task_effort AFTER INSERT OR UPDATE OF status,estimate_seconds ON next_private.tasks
  FOR EACH ROW EXECUTE FUNCTION next_private.track_task_effort();

CREATE FUNCTION next_private.planning_record(workspace text, entity text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
  SELECT CASE entity_type WHEN 'task' THEN
    jsonb_build_object('version',1,'state',work_state,'remainingSeconds',remaining_seconds,'creditSeconds',credit_seconds,'creditBasis',credit_basis)
  WHEN 'project' THEN jsonb_build_object('version',1,'startDate',to_char(start_date,'YYYY-MM-DD'),'targetDate',to_char(target_date,'YYYY-MM-DD'))
  END FROM next_private.project_planning WHERE workspace_id=workspace AND entity_id=entity
$$;
ALTER TABLE next_private.change_events ADD COLUMN planning jsonb;
CREATE FUNCTION next_private.capture_event_planning() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
  NEW.planning := next_private.planning_record(NEW.workspace_id,NEW.entity_id);
  RETURN NEW;
END $$;
CREATE TRIGGER capture_event_planning BEFORE INSERT ON next_private.change_events
  FOR EACH ROW EXECUTE FUNCTION next_private.capture_event_planning();
REVOKE ALL ON FUNCTION next_private.initialize_project_planning(),next_private.track_task_effort(),
  next_private.capture_event_planning(),next_private.planning_record(text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION next_private.planning_record(text,text) TO next_gateway;
COMMIT;
