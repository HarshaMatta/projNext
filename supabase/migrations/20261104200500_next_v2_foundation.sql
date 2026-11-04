-- NX-010 initial schema; no remote migration or provisioning.
-- Canonical metadata lives in entities; typed payload tables join on (workspace_id,id).
BEGIN;
CREATE SCHEMA next_private;
REVOKE ALL ON SCHEMA next_private FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA next_private REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA next_private REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'next_gateway') THEN
    CREATE ROLE next_gateway NOLOGIN NOBYPASSRLS;
  END IF;
  IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'next_gateway' AND
             (rolcanlogin OR rolbypassrls OR rolsuper OR rolcreaterole OR rolcreatedb)) THEN
    RAISE EXCEPTION 'next_gateway must be an unprivileged NOLOGIN NOBYPASSRLS role';
  END IF;
  IF pg_has_role('anon','next_gateway','MEMBER') OR pg_has_role('authenticated','next_gateway','MEMBER') THEN
    RAISE EXCEPTION 'client roles cannot be members of next_gateway';
  END IF;
END $$;

CREATE DOMAIN next_private.entity_id AS text
  CHECK (VALUE COLLATE "C" ~ '^[A-Za-z0-9][A-Za-z0-9._:-]{0,199}$');
CREATE DOMAIN next_private.external_id AS text
  CHECK (length(VALUE) BETWEEN 1 AND 2048 AND VALUE !~ '[[:cntrl:]]');
CREATE DOMAIN next_private.actor_id AS text
  CHECK (length(VALUE) BETWEEN 1 AND 256 AND VALUE !~ '[[:cntrl:]]');
CREATE DOMAIN next_private.safe_counter AS bigint
  CHECK (VALUE BETWEEN 1 AND 9007199254740991);
CREATE DOMAIN next_private.instant AS timestamptz CHECK (isfinite(VALUE));
CREATE DOMAIN next_private.sha256 AS text CHECK (VALUE ~ '^[0-9a-f]{64}$');

CREATE FUNCTION next_private.current_subject() RETURNS uuid
LANGUAGE sql STABLE SET search_path = pg_catalog
AS $$ SELECT nullif(current_setting('next.subject', true), '')::uuid $$;
CREATE FUNCTION next_private.current_workspace() RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog
AS $$ SELECT nullif(current_setting('next.workspace', true), '') $$;
CREATE FUNCTION next_private.valid_zone(value text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog
AS $$ SELECT EXISTS (SELECT FROM pg_timezone_names WHERE name = value) $$;

CREATE TABLE next_private.accounts (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at next_private.instant NOT NULL DEFAULT now()
);
CREATE TABLE next_private.workspaces (
  id next_private.entity_id PRIMARY KEY,
  owner_user_id uuid NOT NULL UNIQUE REFERENCES next_private.accounts(user_id),
  created_at next_private.instant NOT NULL DEFAULT now(),
  last_sequence bigint NOT NULL DEFAULT 0 CHECK (last_sequence BETWEEN 0 AND 9007199254740991)
);
CREATE TABLE next_private.entities (
  workspace_id next_private.entity_id NOT NULL REFERENCES next_private.workspaces(id),
  id next_private.entity_id NOT NULL,
  entity_type text NOT NULL CHECK (entity_type IN
    ('project','task','work_session','source_reference','recurrence_rule',
     'connection','effect_plan','proposal','run','import_session')),
  revision next_private.safe_counter NOT NULL DEFAULT 1,
  created_at next_private.instant NOT NULL DEFAULT now(),
  updated_at next_private.instant NOT NULL DEFAULT now(),
  deleted_at next_private.instant,
  purge_after next_private.instant,
  purged_at next_private.instant,
  scope_inbox boolean NOT NULL DEFAULT false,
  PRIMARY KEY (workspace_id,id),
  UNIQUE (workspace_id,id,entity_type),
  CHECK (updated_at >= created_at),
  CHECK (((deleted_at IS NULL AND purge_after IS NULL AND purged_at IS NULL) OR
         (deleted_at IS NOT NULL AND purge_after = deleted_at + interval '720 hours'
          AND (purged_at IS NULL OR purged_at >= purge_after))) IS TRUE)
);
CREATE INDEX entity_trash_cutoff ON next_private.entities(purge_after) WHERE deleted_at IS NOT NULL AND purged_at IS NULL;

-- A row lock here orders sequence allocation and commit within a workspace.
-- Caller retains the transaction through domain+receipt+event commit.
CREATE FUNCTION next_private.allocate_sequence(wanted_workspace text) RETURNS bigint
LANGUAGE plpgsql SET search_path = pg_catalog
AS $$
DECLARE allocated bigint;
BEGIN
  UPDATE next_private.workspaces SET last_sequence = last_sequence + 1
    WHERE id = wanted_workspace RETURNING last_sequence INTO allocated;
  IF allocated IS NULL THEN RAISE EXCEPTION 'workspace context denied' USING ERRCODE='42501'; END IF;
  RETURN allocated;
END $$;

CREATE TABLE next_private.projects (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  entity_type text GENERATED ALWAYS AS ('project') STORED,
  title text NOT NULL CHECK (title ~ '[^[:space:]]'),
  notes_markdown text NOT NULL DEFAULT '',
  palette text,
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,id,entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type) DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE next_private.recurrence_rules (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  entity_type text GENERATED ALWAYS AS ('recurrence_rule') STORED,
  frequency text NOT NULL CHECK (frequency IN ('daily','weekly','monthly','yearly')),
  interval_count integer NOT NULL DEFAULT 1 CHECK (interval_count = 1),
  anchor text NOT NULL CHECK (anchor IN ('scheduled','completion')),
  time_zone_id text NOT NULL CHECK (next_private.valid_zone(time_zone_id)),
  anchor_local_date date NOT NULL CHECK (isfinite(anchor_local_date)),
  anchor_day_of_month smallint NOT NULL CHECK (anchor_day_of_month BETWEEN 1 AND 31),
  template jsonb NOT NULL CHECK (jsonb_typeof(template) = 'object'),
  edit_policy text NOT NULL DEFAULT 'future_uncompleted' CHECK (edit_policy = 'future_uncompleted'),
  month_end_policy text NOT NULL DEFAULT 'clamp' CHECK (month_end_policy = 'clamp'),
  dst_gap_policy text NOT NULL DEFAULT 'first_valid_local_time' CHECK (dst_gap_policy = 'first_valid_local_time'),
  dst_fold_policy text NOT NULL DEFAULT 'earlier_instant' CHECK (dst_fold_policy = 'earlier_instant'),
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,id,entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type) DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE next_private.tasks (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  entity_type text GENERATED ALWAYS AS ('task') STORED,
  project_id next_private.entity_id,
  project_type text GENERATED ALWAYS AS ('project') STORED,
  parent_id next_private.entity_id,
  parent_type text GENERATED ALWAYS AS ('task') STORED,
  sort_key text NOT NULL CHECK (length(sort_key) > 0),
  title text NOT NULL CHECK (title ~ '[^[:space:]]'),
  description_markdown text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','completed')),
  completed_at next_private.instant,
  due_kind text CHECK (due_kind IN ('date','instant')),
  due_date date CHECK (isfinite(due_date)),
  due_at next_private.instant,
  priority text CHECK (priority IN ('P1','P2','P3','P4')),
  estimate_seconds bigint CHECK (estimate_seconds BETWEEN 1 AND 9007199254740991),
  spent_seconds bigint CHECK (spent_seconds BETWEEN 0 AND 9007199254740991),
  tags text[] NOT NULL DEFAULT '{}' CHECK (array_position(tags,NULL) IS NULL),
  links text[] NOT NULL DEFAULT '{}' CHECK (array_position(links,NULL) IS NULL),
  recurrence_kind text CHECK (recurrence_kind IN ('linked','legacy_unlinked')),
  rule_id next_private.entity_id,
  rule_type text GENERATED ALWAYS AS ('recurrence_rule') STORED,
  occurrence_key text CHECK (length(occurrence_key) > 0),
  occurrence_index bigint CHECK (occurrence_index BETWEEN 0 AND 9007199254740991),
  legacy_frequency text CHECK (legacy_frequency IN ('daily','weekly','monthly','yearly')),
  legacy_anchor text CHECK (legacy_anchor IN ('scheduled','completion')),
  legacy_time_zone_id text CHECK (legacy_time_zone_id IS NULL OR next_private.valid_zone(legacy_time_zone_id)),
  CHECK (status = 'completed' OR completed_at IS NULL),
  CHECK (parent_id IS DISTINCT FROM id),
  CHECK (((due_kind IS NULL AND due_date IS NULL AND due_at IS NULL) OR
         (due_kind = 'date' AND due_date IS NOT NULL AND due_at IS NULL) OR
         (due_kind = 'instant' AND due_date IS NULL AND due_at IS NOT NULL)) IS TRUE),
  CHECK (((recurrence_kind IS NULL AND rule_id IS NULL AND occurrence_key IS NULL AND occurrence_index IS NULL AND legacy_frequency IS NULL AND legacy_anchor IS NULL AND legacy_time_zone_id IS NULL) OR
         (recurrence_kind = 'linked' AND rule_id IS NOT NULL AND occurrence_key IS NOT NULL AND occurrence_index IS NOT NULL AND legacy_frequency IS NULL AND legacy_anchor IS NULL AND legacy_time_zone_id IS NULL) OR
         (recurrence_kind = 'legacy_unlinked' AND rule_id IS NULL AND occurrence_key IS NULL AND occurrence_index IS NULL AND legacy_frequency IS NOT NULL AND legacy_anchor IS NOT NULL)) IS TRUE),
  FOREIGN KEY (workspace_id,project_id,project_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  FOREIGN KEY (workspace_id,parent_id,parent_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  FOREIGN KEY (workspace_id,rule_id,rule_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  UNIQUE (workspace_id,rule_id,occurrence_key),
  UNIQUE (workspace_id,rule_id,occurrence_index),
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,id,entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type) DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE next_private.work_sessions (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  entity_type text GENERATED ALWAYS AS ('work_session') STORED,
  task_id next_private.entity_id NOT NULL,
  task_type text GENERATED ALWAYS AS ('task') STORED,
  timing_kind text NOT NULL CHECK (timing_kind IN ('resolved','legacy_local_unresolved')),
  start_at next_private.instant,
  end_at next_private.instant,
  time_zone_id text CHECK (time_zone_id IS NULL OR next_private.valid_zone(time_zone_id)),
  local_date date CHECK (isfinite(local_date)),
  start_minute smallint CHECK (start_minute BETWEEN 0 AND 1439),
  end_minute smallint CHECK (end_minute BETWEEN 1 AND 1440),
  CHECK (((timing_kind = 'resolved' AND start_at IS NOT NULL AND end_at > start_at
          AND time_zone_id IS NOT NULL AND local_date IS NULL AND start_minute IS NULL AND end_minute IS NULL) OR
         (timing_kind = 'legacy_local_unresolved' AND start_at IS NULL AND end_at IS NULL
          AND local_date IS NOT NULL AND start_minute IS NOT NULL AND end_minute > start_minute)) IS TRUE),
  FOREIGN KEY (workspace_id,task_id,task_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,id,entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type) DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE next_private.source_refs (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  entity_type text GENERATED ALWAYS AS ('source_reference') STORED,
  target_entity_id next_private.entity_id NOT NULL,
  target_entity_type text NOT NULL CHECK (target_entity_type IN ('task','project','work_session')),
  provider text NOT NULL CHECK (length(provider) > 0),
  source_account_id next_private.external_id,
  source_container_id next_private.external_id NOT NULL,
  source_item_id next_private.external_id NOT NULL,
  url text,
  observed_at next_private.instant NOT NULL,
  FOREIGN KEY (workspace_id,target_entity_id,target_entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  UNIQUE NULLS NOT DISTINCT (workspace_id,provider,source_account_id,source_container_id,source_item_id),
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,id,entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type) DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE next_private.connections (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  entity_type text GENERATED ALWAYS AS ('connection') STORED,
  provider text NOT NULL CHECK (length(provider) > 0),
  client_id next_private.external_id NOT NULL,
  capabilities text[] NOT NULL CHECK (capabilities @> ARRAY['read']::text[]
    AND capabilities <@ ARRAY['read','routine_write','submit_proposals']::text[]),
  include_inbox boolean NOT NULL DEFAULT false,
  grant_version next_private.safe_counter NOT NULL DEFAULT 1,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','revoked')),
  revoked_at next_private.instant,
  schedule jsonb CHECK (jsonb_typeof(schedule) = 'object'),
  CHECK ((status='active' AND revoked_at IS NULL) OR (status='revoked' AND revoked_at IS NOT NULL)),
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,id,entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type) DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE next_private.effect_plans (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  entity_type text GENERATED ALWAYS AS ('effect_plan') STORED,
  payload_sha256 next_private.sha256 NOT NULL,
  origin text NOT NULL CHECK (origin IN ('owner','connector','scheduled_run')),
  connection_id next_private.entity_id,
  connection_type text GENERATED ALWAYS AS ('connection') STORED,
  run_id next_private.entity_id,
  run_type text GENERATED ALWAYS AS ('run') STORED,
  requires_review boolean NOT NULL,
  review_reasons text[] NOT NULL DEFAULT '{}',
  status text NOT NULL CHECK (status IN ('prepared','awaiting_review','applied','rejected','invalidated','purged')),
  effects jsonb NOT NULL CHECK (jsonb_typeof(effects) = 'array'),
  CHECK ((status='purged' AND jsonb_array_length(effects)=0) OR
         (status<>'purged' AND jsonb_array_length(effects) BETWEEN 1 AND 100)),
  FOREIGN KEY (workspace_id,connection_id,connection_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  FOREIGN KEY (workspace_id,run_id,run_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,id,entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type) DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE next_private.proposals (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  entity_type text GENERATED ALWAYS AS ('proposal') STORED,
  plan_id next_private.entity_id NOT NULL,
  plan_type text GENERATED ALWAYS AS ('effect_plan') STORED,
  payload_sha256 next_private.sha256 NOT NULL,
  status text NOT NULL CHECK (status IN ('pending','accepted','rejected','stale','purged')),
  review_reasons text[] NOT NULL,
  decision_at next_private.instant,
  approved_by_user_id uuid REFERENCES next_private.accounts(user_id),
  FOREIGN KEY (workspace_id,plan_id,plan_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,id,entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type) DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE next_private.sync_runs (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  entity_type text GENERATED ALWAYS AS ('run') STORED,
  connection_id next_private.entity_id NOT NULL,
  connection_type text GENERATED ALWAYS AS ('connection') STORED,
  occurrence_key text NOT NULL CHECK (length(occurrence_key) > 0),
  scheduled_for next_private.instant,
  started_at next_private.instant,
  finished_at next_private.instant,
  status text NOT NULL CHECK (status IN ('scheduled','running','awaiting_approval','succeeded','partial','failed','missed','cancelled')),
  effect_plan_id next_private.entity_id,
  plan_type text GENERATED ALWAYS AS ('effect_plan') STORED,
  observed bigint NOT NULL DEFAULT 0 CHECK (observed BETWEEN 0 AND 9007199254740991),
  applied bigint NOT NULL DEFAULT 0 CHECK (applied BETWEEN 0 AND 9007199254740991),
  proposed bigint NOT NULL DEFAULT 0 CHECK (proposed BETWEEN 0 AND 9007199254740991),
  rejected bigint NOT NULL DEFAULT 0 CHECK (rejected BETWEEN 0 AND 9007199254740991),
  error_code text,
  source_health text NOT NULL DEFAULT 'unknown' CHECK (source_health IN ('healthy','degraded','unavailable','unknown')),
  FOREIGN KEY (workspace_id,connection_id,connection_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  FOREIGN KEY (workspace_id,effect_plan_id,plan_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  UNIQUE (workspace_id,connection_id,occurrence_key),
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,id,entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type) DEFERRABLE INITIALLY DEFERRED
);

CREATE TABLE next_private.import_sessions (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  entity_type text GENERATED ALWAYS AS ('import_session') STORED,
  manifest_sha256 next_private.sha256 NOT NULL,
  preview_sha256 next_private.sha256 NOT NULL,
  source_container_id next_private.entity_id NOT NULL,
  ready_to_commit boolean NOT NULL DEFAULT false,
  committed_at next_private.instant,
  expires_at next_private.instant NOT NULL,
  exceptions jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(exceptions)='array'),
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,id,entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type) DEFERRABLE INITIALLY DEFERRED
);

ALTER TABLE next_private.workspaces ADD UNIQUE (id,owner_user_id);
ALTER TABLE next_private.proposals ADD UNIQUE (workspace_id,plan_id);
ALTER TABLE next_private.proposals ADD FOREIGN KEY (workspace_id,approved_by_user_id)
  REFERENCES next_private.workspaces(id,owner_user_id);

CREATE TABLE next_private.field_states (
  workspace_id next_private.entity_id NOT NULL,
  task_id next_private.entity_id NOT NULL,
  task_type text GENERATED ALWAYS AS ('task') STORED,
  field text NOT NULL CHECK (field IN ('title','descriptionMarkdown','status','due','priority','estimateSeconds',
    'spentSeconds','tags','links','projectId','parentId','sortKey','recurrence','sessionTiming')),
  last_writer_kind text NOT NULL CHECK (last_writer_kind IN ('owner','assistant','system','import')),
  last_mutation_id next_private.entity_id,
  protected boolean NOT NULL DEFAULT false,
  protected_at next_private.instant,
  PRIMARY KEY (workspace_id,task_id,field),
  FOREIGN KEY (workspace_id,task_id,task_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  CHECK (NOT protected OR protected_at IS NOT NULL)
);
CREATE TABLE next_private.connection_projects (
  workspace_id next_private.entity_id NOT NULL,
  connection_id next_private.entity_id NOT NULL,
  connection_type text GENERATED ALWAYS AS ('connection') STORED,
  project_id next_private.entity_id NOT NULL,
  project_type text GENERATED ALWAYS AS ('project') STORED,
  PRIMARY KEY (workspace_id,connection_id,project_id),
  FOREIGN KEY (workspace_id,connection_id,connection_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  FOREIGN KEY (workspace_id,project_id,project_type) REFERENCES next_private.entities(workspace_id,id,entity_type)
);
CREATE TABLE next_private.entity_project_scopes (
  workspace_id next_private.entity_id NOT NULL,
  entity_id next_private.entity_id NOT NULL,
  project_id next_private.entity_id NOT NULL,
  project_type text GENERATED ALWAYS AS ('project') STORED,
  PRIMARY KEY (workspace_id,entity_id,project_id),
  FOREIGN KEY (workspace_id,entity_id) REFERENCES next_private.entities(workspace_id,id),
  FOREIGN KEY (workspace_id,project_id,project_type) REFERENCES next_private.entities(workspace_id,id,entity_type)
);
CREATE TABLE next_private.plan_targets (
  workspace_id next_private.entity_id NOT NULL,
  plan_id next_private.entity_id NOT NULL,
  plan_type text GENERATED ALWAYS AS ('effect_plan') STORED,
  target_id next_private.entity_id NOT NULL,
  PRIMARY KEY (workspace_id,plan_id,target_id),
  FOREIGN KEY (workspace_id,plan_id,plan_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  FOREIGN KEY (workspace_id,target_id) REFERENCES next_private.entities(workspace_id,id)
);
CREATE TABLE next_private.proposal_sources (
  workspace_id next_private.entity_id NOT NULL,
  proposal_id next_private.entity_id NOT NULL,
  proposal_type text GENERATED ALWAYS AS ('proposal') STORED,
  source_id next_private.entity_id NOT NULL,
  source_type text GENERATED ALWAYS AS ('source_reference') STORED,
  PRIMARY KEY (workspace_id,proposal_id,source_id),
  FOREIGN KEY (workspace_id,proposal_id,proposal_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  FOREIGN KEY (workspace_id,source_id,source_type) REFERENCES next_private.entities(workspace_id,id,entity_type)
);
CREATE TABLE next_private.import_mappings (
  workspace_id next_private.entity_id NOT NULL,
  source_container_id next_private.entity_id NOT NULL,
  source_record_id next_private.entity_id NOT NULL,
  entity_id next_private.entity_id NOT NULL,
  import_session_id next_private.entity_id NOT NULL,
  import_type text GENERATED ALWAYS AS ('import_session') STORED,
  PRIMARY KEY (workspace_id,source_container_id,source_record_id),
  FOREIGN KEY (workspace_id,entity_id) REFERENCES next_private.entities(workspace_id,id),
  FOREIGN KEY (workspace_id,import_session_id,import_type) REFERENCES next_private.entities(workspace_id,id,entity_type)
);
CREATE TABLE next_private.import_evidence (
  workspace_id next_private.entity_id NOT NULL,
  source_container_id next_private.entity_id NOT NULL,
  source_record_id next_private.entity_id NOT NULL,
  evidence jsonb NOT NULL CHECK (jsonb_typeof(evidence) = 'object'),
  PRIMARY KEY (workspace_id,source_container_id,source_record_id),
  FOREIGN KEY (workspace_id,source_container_id,source_record_id)
    REFERENCES next_private.import_mappings(workspace_id,source_container_id,source_record_id)
);
CREATE TABLE next_private.change_events (
  workspace_id next_private.entity_id NOT NULL,
  change_id next_private.entity_id NOT NULL,
  sequence next_private.safe_counter NOT NULL,
  entity_id next_private.entity_id NOT NULL,
  revision next_private.safe_counter NOT NULL,
  kind text NOT NULL CHECK (kind IN ('upsert','tombstone')),
  record jsonb NOT NULL CHECK (jsonb_typeof(record)='object'),
  committed_at next_private.instant NOT NULL DEFAULT now(),
  expires_at next_private.instant NOT NULL,
  PRIMARY KEY (workspace_id,change_id),
  UNIQUE (workspace_id,sequence),
  FOREIGN KEY (workspace_id,entity_id) REFERENCES next_private.entities(workspace_id,id),
  CHECK (expires_at = committed_at + interval '2160 hours')
);
CREATE INDEX change_expiration ON next_private.change_events(expires_at);
CREATE TABLE next_private.mutation_receipts (
  workspace_id next_private.entity_id NOT NULL,
  principal_id next_private.actor_id NOT NULL,
  mutation_id next_private.entity_id NOT NULL,
  receipt_id next_private.entity_id NOT NULL,
  actor_id next_private.actor_id NOT NULL,
  action text NOT NULL CHECK (length(action) > 0),
  entity_id next_private.entity_id NOT NULL,
  entity_type text NOT NULL,
  before_revision bigint NOT NULL CHECK (before_revision BETWEEN 0 AND 9007199254740991),
  after_revision next_private.safe_counter NOT NULL,
  change_id next_private.entity_id NOT NULL,
  sequence next_private.safe_counter NOT NULL,
  committed_at next_private.instant NOT NULL DEFAULT now(),
  outcome text NOT NULL DEFAULT 'applied' CHECK (outcome = 'applied'),
  payload_sha256 next_private.sha256 NOT NULL,
  PRIMARY KEY (workspace_id,principal_id,mutation_id),
  UNIQUE (workspace_id,receipt_id),
  FOREIGN KEY (workspace_id,entity_id,entity_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  CHECK (after_revision > before_revision)
  -- Deliberately no FK to expiring change_events, and no plaintext payload column.
);
CREATE TABLE next_private.task_history (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  task_id next_private.entity_id NOT NULL,
  task_type text GENERATED ALWAYS AS ('task') STORED,
  actor_id next_private.actor_id NOT NULL,
  actor_kind text NOT NULL CHECK (actor_kind IN ('owner','assistant','system','import')),
  before_revision bigint NOT NULL CHECK (before_revision BETWEEN 0 AND 9007199254740991),
  after_revision next_private.safe_counter NOT NULL,
  changed_fields text[] NOT NULL,
  record jsonb CHECK (jsonb_typeof(record)='object'),
  changed_at next_private.instant NOT NULL DEFAULT now(),
  expires_at next_private.instant NOT NULL,
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,task_id,task_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  CHECK (after_revision > before_revision),
  CHECK (expires_at = changed_at + interval '2160 hours')
);
CREATE INDEX history_expiration ON next_private.task_history(expires_at);
CREATE TABLE next_private.snapshot_leases (
  workspace_id next_private.entity_id NOT NULL,
  id next_private.entity_id NOT NULL,
  user_id uuid NOT NULL,
  connection_id next_private.entity_id,
  connection_type text GENERATED ALWAYS AS ('connection') STORED,
  grant_version next_private.safe_counter,
  cutoff_sequence bigint NOT NULL CHECK (cutoff_sequence BETWEEN 0 AND 9007199254740991),
  created_at next_private.instant NOT NULL DEFAULT now(),
  expires_at next_private.instant NOT NULL,
  PRIMARY KEY (workspace_id,id),
  FOREIGN KEY (workspace_id,user_id) REFERENCES next_private.workspaces(id,owner_user_id),
  FOREIGN KEY (workspace_id,connection_id,connection_type) REFERENCES next_private.entities(workspace_id,id,entity_type),
  CHECK (expires_at > created_at AND expires_at <= created_at + interval '24 hours')
);
CREATE INDEX snapshot_expiration ON next_private.snapshot_leases(expires_at);

CREATE INDEX task_project_order ON next_private.tasks(workspace_id,project_id,sort_key,id);
CREATE INDEX task_due_date ON next_private.tasks(workspace_id,due_date) WHERE due_kind='date';
CREATE INDEX task_due_instant ON next_private.tasks(workspace_id,due_at) WHERE due_kind='instant';
CREATE INDEX session_interval ON next_private.work_sessions(workspace_id,start_at,end_at) WHERE timing_kind='resolved';
CREATE INDEX session_task ON next_private.work_sessions(workspace_id,task_id);
CREATE INDEX source_target ON next_private.source_refs(workspace_id,target_entity_id);

-- The gateway supplies context only after cryptographic and authoritative session/grant checks.
-- These tenant policies do not replace per-project/protection/approval checks in the service.
ALTER TABLE next_private.accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE next_private.accounts FORCE ROW LEVEL SECURITY;
CREATE POLICY own_account ON next_private.accounts TO next_gateway
  USING (user_id=next_private.current_subject())
  WITH CHECK (user_id=next_private.current_subject());
ALTER TABLE next_private.workspaces ENABLE ROW LEVEL SECURITY;
ALTER TABLE next_private.workspaces FORCE ROW LEVEL SECURITY;
CREATE POLICY owner_workspace_lookup ON next_private.workspaces FOR SELECT TO next_gateway
  USING (owner_user_id=next_private.current_subject());
CREATE POLICY own_workspace ON next_private.workspaces TO next_gateway
  USING (owner_user_id=next_private.current_subject() AND id=next_private.current_workspace())
  WITH CHECK (owner_user_id=next_private.current_subject() AND id=next_private.current_workspace());
DO $$
DECLARE name text;
BEGIN
  FOR name IN SELECT tablename FROM pg_tables WHERE schemaname='next_private' AND tablename NOT IN ('accounts','workspaces') LOOP
    EXECUTE format('ALTER TABLE next_private.%I ENABLE ROW LEVEL SECURITY',name);
    EXECUTE format('ALTER TABLE next_private.%I FORCE ROW LEVEL SECURITY',name);
    EXECUTE format('CREATE POLICY tenant_context ON next_private.%I TO next_gateway USING
      (workspace_id=next_private.current_workspace() AND EXISTS
        (SELECT FROM next_private.workspaces w WHERE w.id=workspace_id AND w.owner_user_id=next_private.current_subject()))
      WITH CHECK (workspace_id=next_private.current_workspace() AND EXISTS
        (SELECT FROM next_private.workspaces w WHERE w.id=workspace_id AND w.owner_user_id=next_private.current_subject()))',name);
  END LOOP;
END $$;

CREATE FUNCTION next_private.guard_entity_lifecycle() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog
AS $$
BEGIN
  IF (NEW.workspace_id,NEW.id,NEW.entity_type,NEW.created_at) IS DISTINCT FROM
     (OLD.workspace_id,OLD.id,OLD.entity_type,OLD.created_at) THEN
    RAISE EXCEPTION 'entity identity/type/creation are immutable' USING ERRCODE='23514';
  END IF;
  IF NEW.revision <> OLD.revision+1 THEN
    RAISE EXCEPTION 'revision must advance by one' USING ERRCODE='23514';
  END IF;
  IF OLD.purged_at IS NOT NULL THEN
    RAISE EXCEPTION 'purged identity cannot be modified or resurrected' USING ERRCODE='23514';
  END IF;
  IF OLD.deleted_at IS NOT NULL AND NEW.deleted_at IS NULL AND
     clock_timestamp() >= OLD.purge_after THEN
    RAISE EXCEPTION 'restore window expired' USING ERRCODE='23514';
  END IF;
  IF OLD.deleted_at IS NOT NULL AND NEW.deleted_at IS NOT NULL AND NEW.deleted_at <> OLD.deleted_at THEN
    RAISE EXCEPTION 'deletion cutoff is immutable' USING ERRCODE='23514';
  END IF;
  IF NEW.purged_at IS NOT NULL AND clock_timestamp() < NEW.purge_after THEN
    RAISE EXCEPTION 'cannot purge recoverable content early' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER entity_lifecycle BEFORE UPDATE ON next_private.entities
FOR EACH ROW EXECUTE FUNCTION next_private.guard_entity_lifecycle();

-- Deferred metadata/body coherence allows a transaction to create/purge both atomically.
CREATE FUNCTION next_private.assert_entity_body() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog
AS $$
DECLARE ws text; entity text; kind text; purged timestamptz; body_table text; found_body boolean;
BEGIN
  IF TG_TABLE_NAME='entities' THEN
    ws:=COALESCE(NEW.workspace_id,OLD.workspace_id); entity:=COALESCE(NEW.id,OLD.id);
  ELSE
    ws:=COALESCE(NEW.workspace_id,OLD.workspace_id); entity:=COALESCE(NEW.id,OLD.id);
  END IF;
  SELECT entity_type,purged_at INTO kind,purged FROM next_private.entities WHERE workspace_id=ws AND id=entity;
  IF NOT FOUND THEN RETURN NULL; END IF;
  body_table:=CASE kind
    WHEN 'project' THEN 'projects' WHEN 'task' THEN 'tasks' WHEN 'work_session' THEN 'work_sessions'
    WHEN 'source_reference' THEN 'source_refs' WHEN 'recurrence_rule' THEN 'recurrence_rules'
    WHEN 'connection' THEN 'connections' WHEN 'effect_plan' THEN 'effect_plans' WHEN 'proposal' THEN 'proposals'
    WHEN 'run' THEN 'sync_runs' WHEN 'import_session' THEN 'import_sessions' END;
  EXECUTE format('SELECT EXISTS (SELECT FROM next_private.%I WHERE workspace_id=$1 AND id=$2)',body_table)
    INTO found_body USING ws,entity;
  IF found_body <> (purged IS NULL) THEN
    RAISE EXCEPTION 'entity metadata/body mismatch for %',entity USING ERRCODE='23514';
  END IF;
  RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER entity_body AFTER INSERT OR UPDATE ON next_private.entities
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION next_private.assert_entity_body();

CREATE CONSTRAINT TRIGGER entity_body AFTER INSERT OR UPDATE OR DELETE ON next_private.projects
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION next_private.assert_entity_body();

CREATE CONSTRAINT TRIGGER entity_body AFTER INSERT OR UPDATE OR DELETE ON next_private.recurrence_rules
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION next_private.assert_entity_body();

CREATE CONSTRAINT TRIGGER entity_body AFTER INSERT OR UPDATE OR DELETE ON next_private.tasks
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION next_private.assert_entity_body();

CREATE CONSTRAINT TRIGGER entity_body AFTER INSERT OR UPDATE OR DELETE ON next_private.work_sessions
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION next_private.assert_entity_body();

CREATE CONSTRAINT TRIGGER entity_body AFTER INSERT OR UPDATE OR DELETE ON next_private.source_refs
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION next_private.assert_entity_body();

CREATE CONSTRAINT TRIGGER entity_body AFTER INSERT OR UPDATE OR DELETE ON next_private.connections
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION next_private.assert_entity_body();

CREATE CONSTRAINT TRIGGER entity_body AFTER INSERT OR UPDATE OR DELETE ON next_private.effect_plans
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION next_private.assert_entity_body();

CREATE CONSTRAINT TRIGGER entity_body AFTER INSERT OR UPDATE OR DELETE ON next_private.proposals
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION next_private.assert_entity_body();

CREATE CONSTRAINT TRIGGER entity_body AFTER INSERT OR UPDATE OR DELETE ON next_private.sync_runs
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION next_private.assert_entity_body();

CREATE CONSTRAINT TRIGGER entity_body AFTER INSERT OR UPDATE OR DELETE ON next_private.import_sessions
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION next_private.assert_entity_body();

GRANT USAGE ON SCHEMA next_private TO next_gateway;
GRANT SELECT,INSERT,UPDATE ON ALL TABLES IN SCHEMA next_private TO next_gateway;
-- Lifetime identity/receipt rows cannot be removed or rewritten by the mutation role.
REVOKE UPDATE ON next_private.mutation_receipts FROM next_gateway;
GRANT DELETE ON next_private.projects,next_private.tasks,next_private.work_sessions,
  next_private.source_refs,next_private.recurrence_rules,next_private.connections,
  next_private.effect_plans,next_private.proposals,next_private.sync_runs,next_private.import_sessions,
  next_private.field_states,next_private.connection_projects,next_private.plan_targets,next_private.proposal_sources,
  next_private.import_evidence,next_private.change_events,next_private.task_history,next_private.snapshot_leases TO next_gateway;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA next_private TO next_gateway;
REVOKE ALL ON ALL TABLES IN SCHEMA next_private FROM PUBLIC,anon,authenticated;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA next_private FROM PUBLIC,anon,authenticated;
REVOKE ALL ON SCHEMA next_private FROM PUBLIC,anon,authenticated;
COMMIT;
