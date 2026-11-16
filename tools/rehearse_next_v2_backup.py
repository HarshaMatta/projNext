#!/usr/bin/env python3
"""Read-only hosted Auth/application export, then restore in isolated local PG17.

Raw backups/errors remain in a private directory outside the repository. No
Supabase CLI JIT role, hosted DDL, credentials in arguments, or hosted restore.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import time
import uuid

IMAGE = "postgres:17.11@sha256:ff87138949ad9a46f32ff23bd6852b52ce024a13dffe9b4087be98292cdd3b4f"
ROOT = Path(__file__).resolve().parents[1]
SCHEMAS = ("auth", "public", "next_private")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def canonical_metadata(data):
    entries = [json.loads(line) for line in data.splitlines() if line]
    for entry in entries:
        if entry['acl'] is not None:
            entry['acl'].sort()
    entries.sort(key=lambda e: (e['kind'], e['name'], e['owner']))
    return json.dumps(entries, sort_keys=True, separators=(',', ':')).encode()


def normalized_schema(data):
    # Compare definitions in dump order. ACL statement ordering and public's
    # provider-specific initial ACL baseline vary; compare effective catalog ACLs
    # independently below instead of ignoring an actual permission difference.
    return b"\n".join(line for line in data.splitlines()
                      if line.strip() and not line.startswith((b"\\restrict ", b"\\unrestrict ",
                          b"--", b"GRANT ", b"REVOKE ", b"ALTER DEFAULT PRIVILEGES ")))


METADATA = r"""
WITH objects AS (
 SELECT 'schema' kind,nspname name,pg_get_userbyid(nspowner) owner,
   ARRAY(SELECT x::text FROM unnest(coalesce(nspacl,acldefault('n',nspowner))) x ORDER BY x::text) acl,
   NULL::text details FROM pg_namespace WHERE nspname IN ('auth','public','next_private')
 UNION ALL
 SELECT 'relation',n.nspname||'.'||c.relname,pg_get_userbyid(c.relowner),
   ARRAY(SELECT x::text FROM unnest(coalesce(c.relacl,acldefault(CASE WHEN c.relkind='S' THEN 's'::"char" ELSE 'r'::"char" END,c.relowner))) x ORDER BY x::text),
   jsonb_build_object('rls',c.relrowsecurity,'force_rls',c.relforcerowsecurity)::text
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('auth','public','next_private') AND c.relkind IN ('r','p','S','v','m')
 UNION ALL
 SELECT 'column',n.nspname||'.'||c.relname||'.'||a.attname,pg_get_userbyid(c.relowner),
   ARRAY(SELECT x::text FROM unnest(a.attacl) x ORDER BY x::text),NULL
 FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname IN ('auth','public','next_private') AND a.attacl IS NOT NULL
 UNION ALL
 SELECT 'function',n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',pg_get_userbyid(p.proowner),
   ARRAY(SELECT x::text FROM unnest(coalesce(p.proacl,acldefault('f',p.proowner))) x ORDER BY x::text),NULL
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('auth','public','next_private')
 UNION ALL
 SELECT 'type',n.nspname||'.'||t.typname,pg_get_userbyid(t.typowner),
   ARRAY(SELECT x::text FROM unnest(coalesce(t.typacl,acldefault('T',t.typowner))) x ORDER BY x::text),NULL
 FROM pg_type t JOIN pg_namespace n ON n.oid=t.typnamespace WHERE n.nspname IN ('auth','public','next_private')
 UNION ALL
 SELECT 'default_acl',coalesce(n.nspname,'*')||'.'||d.defaclobjtype::text,pg_get_userbyid(d.defaclrole),
   ARRAY(SELECT x::text FROM unnest(d.defaclacl) x ORDER BY x::text),NULL
 FROM pg_default_acl d LEFT JOIN pg_namespace n ON n.oid=d.defaclnamespace
 WHERE n.nspname IN ('auth','public','next_private')
 UNION ALL
 SELECT 'role',rolname,rolname,NULL,
   jsonb_build_object('super',rolsuper,'inherit',rolinherit,'create_role',rolcreaterole,'create_db',rolcreatedb,
     'login',rolcanlogin,'replication',rolreplication,'bypass_rls',rolbypassrls,'limit',rolconnlimit,
     'valid_until',rolvaliduntil,'config',rolconfig)::text
 FROM pg_roles WHERE rolname NOT LIKE 'pg_%' AND rolname<>'restore_admin'
 UNION ALL
 SELECT 'membership',r.rolname||'->'||m.rolname,m.rolname,NULL,
   jsonb_build_object('admin',a.admin_option,'inherit',a.inherit_option,'set',a.set_option)::text
 FROM pg_auth_members a JOIN pg_roles r ON r.oid=a.roleid JOIN pg_roles m ON m.oid=a.member
 WHERE m.rolname<>'restore_admin'
)
SELECT row_to_json(o) FROM (SELECT * FROM objects ORDER BY kind,name,owner) o;
"""


LEDGER = r"""
SET LOCAL timezone='UTC';
SELECT format('SELECT json_build_object(''table'',%L,''rows'',count(*),''sha256'',encode(sha256(convert_to(coalesce(string_agg(h,E''\n'' ORDER BY h),''''),''UTF8'')),''hex'')) FROM (SELECT encode(sha256(convert_to(to_jsonb(t)::text,''UTF8'')),''hex'') h FROM %I.%I t) rows;',
 n.nspname||'.'||c.relname,n.nspname,c.relname)
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname IN ('auth','public','next_private') AND c.relkind IN ('r','p')
ORDER BY n.nspname,c.relname
\gexec
SELECT format('SELECT json_build_object(''sequence'',%L,''last_value'',last_value,''is_called'',is_called) FROM %I.%I;',n.nspname||'.'||c.relname,n.nspname,c.relname)
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname IN ('auth','public','next_private') AND c.relkind='S'
ORDER BY n.nspname,c.relname
\gexec
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--project-ref', required=True)
    parser.add_argument('--host', required=True, help='Verified session pooler host')
    parser.add_argument('--private-dir', type=Path, required=True)
    parser.add_argument('--report', type=Path, required=True)
    args = parser.parse_args()
    if not re.fullmatch(r'[a-z]{20}', args.project_ref):
        parser.error('Expected a hosted project reference')
    if not re.fullmatch(r'aws-[0-9]+-[a-z0-9-]+\.pooler\.supabase\.com', args.host):
        parser.error('Expected an official session pooler hostname')
    private = args.private_dir.resolve()
    if private == ROOT or ROOT in private.parents:
        parser.error('Raw recovery files must remain outside the source checkout')
    if private.stat().st_mode & 0o077:
        parser.error('Private directory must have mode 0700')
    password = private / 'database.password'
    ca = private / 'supabase-ca-2021.crt'
    if password.stat().st_mode & 0o077:
        parser.error('Password file must have mode 0600')
    os.umask(0o077)
    raw = private / ('export-' + datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ'))
    raw.mkdir(mode=0o700)
    env = {k: v for k, v in os.environ.items() if not k.startswith('PG')}
    env.update(PGHOST=args.host, PGPORT='5432', PGUSER='postgres.' + args.project_ref,
               PGDATABASE='postgres', PGPASSWORD=password.read_text(), PGSSLMODE='verify-full',
               PGSSLROOTCERT='/tmp/nx063-ca.crt', PGAPPNAME='nx063-readonly-recovery', PGCONNECT_TIMEOUT='15')
    container = 'nx063-restore-' + uuid.uuid4().hex[:12]
    snapshot_client = 'nx063-snapshot-' + uuid.uuid4().hex[:12]
    holder = None
    started = False
    stage = 'initializing'
    report = {'project_ref': args.project_ref, 'started_at': datetime.now(timezone.utc).isoformat(),
              'image': IMAGE, 'scope': list(SCHEMAS),
              'excluded': ['other managed schemas', 'Storage object bytes', 'Edge functions/config/secrets',
                           'role password hashes'],
              'hosted_changes_executed': False, 'passed': False,
              'tls': 'verify-full with Supabase Root 2021 CA', 'ca_sha256': digest(ca.read_bytes()),
              'restore_network': 'none', 'restore_host_mounts': [], 'restore_storage': 'tmpfs'}

    def client(program, *options):
        command = ['docker', 'run', '--rm', '-i', '--pull=never', '--mount',
                   f'type=bind,source={ca},target=/tmp/nx063-ca.crt,readonly']
        for name in ('PGHOST','PGPORT','PGUSER','PGDATABASE','PGPASSWORD','PGSSLMODE','PGSSLROOTCERT','PGAPPNAME','PGCONNECT_TIMEOUT'):
            command += ['--env', name]
        return command + ['--entrypoint', program, IMAGE, *options]

    def run(command, data=None, source=False, label='command'):
        result = subprocess.run(command, input=data, capture_output=True,
                                env=env if source else {k:v for k,v in os.environ.items() if not k.startswith('PG')},
                                timeout=600)
        (raw / (label + '.stderr')).write_bytes(result.stderr)
        if result.returncode:
            raise RuntimeError(label + ' failed; diagnostic retained privately')
        return result.stdout

    def local(program, *options):
        return ['docker', 'exec', '-i', container, program, *options]

    def local_sql(sql, label):
        return run(local('psql', '-XqAt', '-U', 'restore_admin', '-d', 'postgres',
                         '-v', 'ON_ERROR_STOP=1'), sql.encode(), label=label)

    try:
        stage = 'read-only snapshot'
        holder_error = (raw / 'snapshot.stderr').open('wb')
        holder_command = client('psql','-XqAt','-v','ON_ERROR_STOP=1')
        holder_command[2:2] = ['--name', snapshot_client]
        holder = subprocess.Popen(holder_command, env=env,
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=holder_error)
        holder.stdin.write(b"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY; SET LOCAL idle_in_transaction_session_timeout='15min'; SELECT json_build_object('snapshot',pg_export_snapshot(),'server_version',current_setting('server_version'),'read_only',current_setting('transaction_read_only'));\n")
        holder.stdin.flush()
        state = json.loads(holder.stdout.readline())
        if state['read_only'] != 'on' or not re.fullmatch(r'[A-Fa-f0-9-]+', state['snapshot']):
            raise RuntimeError('Expected a read-only exported snapshot')
        report.update(source_server_version=state['server_version'], source_transaction_read_only=True)
        snapshot = state['snapshot']
        source_begin = "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY; SET TRANSACTION SNAPSHOT '" + snapshot + "';\n"
        stage = 'source data ledger'
        ledger = run(client('psql','-XqAt','-v','ON_ERROR_STOP=1'),
                     (source_begin + LEDGER + '\nCOMMIT;\n').encode(), source=True, label='source-ledger')
        (raw / 'source-ledger.jsonl').write_bytes(ledger)
        metadata = run(client('psql','-XqAt','-v','ON_ERROR_STOP=1'),
                       (source_begin + METADATA + '\nCOMMIT;\n').encode(), source=True, label='source-metadata')
        (raw / 'source-metadata.jsonl').write_bytes(metadata)
        # Supabase's pg_init_privs baseline for public differs from vanilla initdb.
        # pg_dump omits the inherited PUBLIC USAGE grant. Export the effective
        # PUBLIC schema ACL separately so a vanilla restore can reproduce it.
        public_acl = "REVOKE ALL ON SCHEMA public FROM PUBLIC;\n"
        for entry in json.loads(canonical_metadata(metadata)):
            if entry['kind'] == 'schema' and entry['name'] == 'public':
                for acl in entry['acl']:
                    if acl.startswith('='):
                        privileges = acl.split('=',1)[1].split('/',1)[0]
                        if privileges not in ('', 'U', 'C', 'UC', 'CU'):
                            raise RuntimeError('Unexpected PUBLIC schema ACL; review before restore')
                        for code, name in [('U','USAGE'),('C','CREATE')]:
                            if code in privileges:
                                public_acl += f'GRANT {name} ON SCHEMA public TO PUBLIC;\n'
        (raw / 'public-baseline.sql').write_text(public_acl)
        schema_args = [arg for schema in SCHEMAS for arg in ('--schema',schema)]
        stage = 'logical export'
        dump = run(client('pg_dump','--format=custom','--snapshot='+snapshot,*schema_args),
                   source=True, label='pg-dump')
        (raw / 'database.dump').write_bytes(dump)
        schema = run(client('pg_dump','--schema-only','--snapshot='+snapshot,*schema_args),
                     source=True, label='source-schema')
        (raw / 'source-schema.sql').write_bytes(schema)
        roles = run(client('pg_dumpall','--roles-only','--no-role-passwords'),
                    source=True, label='roles')
        (raw / 'roles.sql').write_bytes(roles)
        holder.stdin.write(b'ROLLBACK;\n\\q\n'); holder.stdin.flush()
        holder.wait(timeout=30)
        holder_error.close()
        if holder.returncode:
            raise RuntimeError('Snapshot connection closed unexpectedly')
        report['artifacts'] = {name: {'bytes': (raw/name).stat().st_size,
                                     'sha256': digest((raw/name).read_bytes())}
                               for name in ('database.dump','roles.sql','public-baseline.sql','source-schema.sql','source-ledger.jsonl','source-metadata.jsonl')}
        stage = 'isolated restore startup'
        run(['docker','run','--detach','--rm','--pull=never','--network=none','--tmpfs',
             '/var/lib/postgresql/data:rw,noexec,nosuid','--name',container,
             '-e','POSTGRES_HOST_AUTH_METHOD=trust','-e','POSTGRES_USER=restore_admin',
             '-e','POSTGRES_DB=postgres',IMAGE], label='restore-start')
        started = True
        for _ in range(150):
            ready = subprocess.run(local('pg_isready','-U','restore_admin','-d','postgres'),capture_output=True)
            if ready.returncode == 0:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError('Disposable restore database did not become ready')
        stage = 'restore roles'
        # Standard PG17 requires explicit ADMIN OPTION for a named GRANTED BY role.
        # The hosted bootstrap grantor has provider privileges absent in vanilla PG.
        # Preserve role attributes/options and membership edges; attribute grants to
        # the disposable bootstrap instead. The untouched original is the backup.
        local_roles = re.sub(r' GRANTED BY [^;\n]+;', ';', roles.decode())
        report['local_role_grantor_adaptation'] = 'membership grantor becomes restore_admin; original roles.sql retained'
        local_sql(local_roles, 'restore-roles')
        # Standard PG dependencies used by Supabase Auth functions/default expressions.
        local_sql('CREATE SCHEMA extensions; CREATE EXTENSION pgcrypto WITH SCHEMA extensions; CREATE EXTENSION "uuid-ossp" WITH SCHEMA extensions;', 'restore-prerequisites')
        stage = 'restore archive'
        run(local('pg_restore','-U','restore_admin','-d','postgres','--clean','--if-exists',
                  '--exit-on-error','--single-transaction'), dump, label='pg-restore')
        local_sql('ALTER DATABASE postgres OWNER TO postgres;', 'restore-database-owner')
        local_sql(public_acl, 'restore-public-baseline')
        report['local_public_acl_adaptation'] = 'public-baseline.sql reproduces source PUBLIC privileges omitted by provider pg_init_privs baseline'
        stage = 'compare restored state'
        restored_ledger = local_sql('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;\n'+LEDGER+'\nCOMMIT;', 'restored-ledger')
        (raw/'restored-ledger.jsonl').write_bytes(restored_ledger)
        restored_schema = run(local('pg_dump','-U','restore_admin','-d','postgres','--schema-only',*schema_args), label='restored-schema')
        (raw/'restored-schema.sql').write_bytes(restored_schema)
        restored_metadata = local_sql('BEGIN READ ONLY;\n'+METADATA+'\nCOMMIT;', 'restored-metadata')
        (raw/'restored-metadata.jsonl').write_bytes(restored_metadata)
        entries = [json.loads(line) for line in ledger.splitlines() if line]
        report.update(tables_verified=sum('table' in x for x in entries),
                      rows_verified=sum(x.get('rows',0) for x in entries),
                      sequences_verified=sum('sequence' in x for x in entries),
                      row_and_sequence_hashes_match=ledger == restored_ledger,
                      schema_definitions_match=normalized_schema(schema) == normalized_schema(restored_schema),
                      owners_grants_rls_role_attributes_memberships_match=canonical_metadata(metadata) == canonical_metadata(restored_metadata),
                      source_metadata_sha256=digest(canonical_metadata(metadata)), restored_metadata_sha256=digest(canonical_metadata(restored_metadata)),
                      source_schema_sha256=digest(normalized_schema(schema)),
                      restored_schema_sha256=digest(normalized_schema(restored_schema)),
                      source_ledger_sha256=digest(ledger), restored_ledger_sha256=digest(restored_ledger))
        if not all(report[k] for k in ('row_and_sequence_hashes_match','schema_definitions_match',
                                      'owners_grants_rls_role_attributes_memberships_match')):
            raise RuntimeError('Restored state differs; raw comparison retained privately')
        report['passed'] = True
    except Exception as error:
        report['failed_stage'] = stage
        report['error'] = str(error) if isinstance(error, RuntimeError) else type(error).__name__
    finally:
        if holder and holder.poll() is None:
            try:
                holder.stdin.write(b'ROLLBACK;\n\\q\n'); holder.stdin.flush()
                holder.stdin.close()
                holder.wait(timeout=10)
            except (OSError, subprocess.TimeoutExpired):
                subprocess.run(['docker','rm','--force',snapshot_client],capture_output=True,timeout=30)
                holder.kill()
                holder.wait(timeout=10)
        if started:
            result = subprocess.run(['docker','rm','--force',container],capture_output=True,timeout=30)
            report['restore_container_removed'] = result.returncode == 0
            if result.returncode:
                report['passed'] = False
        report['finished_at'] = datetime.now(timezone.utc).isoformat()
        args.report.write_text(json.dumps(report,indent=2)+'\n')
        print(json.dumps(report,indent=2))
        print('Raw recovery directory (private):',raw)
    raise SystemExit(0 if report['passed'] else 1)


if __name__ == '__main__':
    main()
