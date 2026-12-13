BEGIN;

-- Minimal lifetime linkage, never cached plaintext, for a mutation's related effects.
CREATE TABLE next_private.mutation_related_receipts (
  workspace_id next_private.entity_id NOT NULL,
  principal_id text NOT NULL,
  mutation_id next_private.entity_id NOT NULL,
  related_mutation_id next_private.entity_id NOT NULL,
  PRIMARY KEY (workspace_id,principal_id,mutation_id,related_mutation_id),
  FOREIGN KEY (workspace_id,principal_id,mutation_id)
    REFERENCES next_private.mutation_receipts(workspace_id,principal_id,mutation_id),
  FOREIGN KEY (workspace_id,principal_id,related_mutation_id)
    REFERENCES next_private.mutation_receipts(workspace_id,principal_id,mutation_id)
);
ALTER TABLE next_private.mutation_related_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE next_private.mutation_related_receipts FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_context ON next_private.mutation_related_receipts TO next_gateway
  USING (workspace_id=next_private.current_workspace())
  WITH CHECK (workspace_id=next_private.current_workspace());
GRANT SELECT,INSERT ON next_private.mutation_related_receipts TO next_gateway;

ALTER TABLE next_private.snapshot_leases ADD COLUMN entity_types text[] NOT NULL DEFAULT ARRAY['task'];
ALTER TABLE next_private.snapshot_leases ADD COLUMN domain_materialized boolean NOT NULL DEFAULT false;
CREATE TABLE next_private.snapshot_domain_records (
  workspace_id next_private.entity_id NOT NULL,
  snapshot_id next_private.entity_id NOT NULL,
  entity_id next_private.entity_id NOT NULL,
  entity_type text NOT NULL,
  record jsonb NOT NULL,
  PRIMARY KEY (workspace_id,snapshot_id,entity_id),
  FOREIGN KEY (workspace_id,snapshot_id) REFERENCES next_private.snapshot_leases(workspace_id,id) ON DELETE CASCADE
);
ALTER TABLE next_private.snapshot_domain_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE next_private.snapshot_domain_records FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_context ON next_private.snapshot_domain_records TO next_gateway
  USING (workspace_id=next_private.current_workspace())
  WITH CHECK (workspace_id=next_private.current_workspace());
GRANT SELECT,INSERT ON next_private.snapshot_domain_records TO next_gateway;

CREATE FUNCTION next_private.wire_instant(value timestamptz) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path=pg_catalog
AS $$ SELECT to_char(value AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') $$;
REVOKE ALL ON FUNCTION next_private.wire_instant(timestamptz) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION next_private.wire_instant(timestamptz) TO next_gateway;

-- Invoker rights: the verified transaction still supplies tenant context and RLS.
CREATE FUNCTION next_private.canonical_record(wanted_id text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('id',e.id,'workspaceId',e.workspace_id,'revision',e.revision,
   'createdAt',next_private.wire_instant(e.created_at),'updatedAt',next_private.wire_instant(e.updated_at),'deletedAt',next_private.wire_instant(e.deleted_at),'purgeAfter',next_private.wire_instant(e.purge_after))
 || CASE e.entity_type
 WHEN 'project' THEN (SELECT jsonb_build_object('title',p.title,'notesMarkdown',p.notes_markdown,'palette',p.palette)
   FROM next_private.projects p WHERE (p.workspace_id,p.id)=(e.workspace_id,e.id))
 WHEN 'work_session' THEN (SELECT jsonb_build_object('taskId',s.task_id,'timing',
   CASE s.timing_kind WHEN 'resolved' THEN jsonb_build_object('kind','resolved','startAt',next_private.wire_instant(s.start_at),'endAt',next_private.wire_instant(s.end_at),'timeZoneId',s.time_zone_id)
   ELSE jsonb_build_object('kind','legacy_local_unresolved','localDate',s.local_date,'startMinute',s.start_minute,'endMinute',s.end_minute,'timeZoneId',s.time_zone_id) END)
   FROM next_private.work_sessions s WHERE (s.workspace_id,s.id)=(e.workspace_id,e.id))
 WHEN 'task' THEN (SELECT jsonb_build_object('projectId',t.project_id,'parentId',t.parent_id,'sortKey',t.sort_key,
   'title',t.title,'descriptionMarkdown',t.description_markdown,'status',t.status,'completedAt',next_private.wire_instant(t.completed_at),
   'due',CASE t.due_kind WHEN 'date' THEN jsonb_build_object('kind','date','date',t.due_date)
      WHEN 'instant' THEN jsonb_build_object('kind','instant','at',next_private.wire_instant(t.due_at)) ELSE NULL END,
   'priority',t.priority,'estimateSeconds',t.estimate_seconds,'spentSeconds',t.spent_seconds,'tags',t.tags,'links',t.links,
   'recurrence',CASE t.recurrence_kind WHEN 'linked' THEN jsonb_build_object('kind','linked','ruleId',t.rule_id,'occurrenceKey',t.occurrence_key,'occurrenceIndex',t.occurrence_index)
      WHEN 'legacy_unlinked' THEN jsonb_build_object('kind','legacy_unlinked','frequency',t.legacy_frequency,'anchor',t.legacy_anchor,'timeZoneId',t.legacy_time_zone_id) ELSE NULL END,
   'fieldStates',coalesce((SELECT jsonb_agg(jsonb_build_object('field',f.field,'lastWriterKind',f.last_writer_kind,
      'lastMutationId',f.last_mutation_id,'protected',f.protected,'protectedAt',next_private.wire_instant(f.protected_at)) ORDER BY f.field)
      FROM next_private.field_states f WHERE (f.workspace_id,f.task_id)=(t.workspace_id,t.id)),'[]'::jsonb))
   FROM next_private.tasks t WHERE (t.workspace_id,t.id)=(e.workspace_id,e.id))
 ELSE NULL END
 FROM next_private.entities e WHERE e.workspace_id=next_private.current_workspace() AND e.id=wanted_id AND e.purged_at IS NULL
$$;
REVOKE ALL ON FUNCTION next_private.canonical_record(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION next_private.canonical_record(text) TO next_gateway;
DO $$ BEGIN
 IF EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN
  REVOKE ALL ON FUNCTION next_private.wire_instant(timestamptz), next_private.canonical_record(text) FROM service_role;
 END IF;
END $$;
COMMIT;
