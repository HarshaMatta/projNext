#!/usr/bin/env python3
"""Validate NX-005 contract schemas, examples and reference policy vectors; no service calls.

Install planning/next-v2/contracts/requirements-validation.txt in an isolated environment.
These checks prove schema shape and reference-vector coherence, not server behavior or acceptance.
"""
import hashlib
import calendar
from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo
import json
from pathlib import Path
import sys

try:
    from jsonschema import Draft202012Validator, FormatChecker
    from openapi_spec_validator import validate
except ImportError:
    sys.exit('Install planning/next-v2/contracts/requirements-validation.txt in an isolated environment first')

ROOT = Path(__file__).resolve().parents[1]
CONTRACTS = ROOT / 'planning/next-v2/contracts'


def require(condition, message):
    if not condition:
        raise ValueError(message)



def authorization_vector(facts):
    """Reference decision oracle over verified facts; this is not a JWT verifier or service."""
    def result(outcome, *reasons):
        return {'outcome': outcome, 'reasons': list(reasons)}
    identity_flags = ('jwtVerified', 'sessionActive', 'issuerMatches', 'audienceMatches', 'clientMatches')
    if not all(facts[k] for k in identity_flags):
        return result('deny', 'invalid_identity')
    if not facts['workspaceOwned']:
        return result('deny', 'workspace_denied')
    if facts['directDomainTableAccess']:
        return result('deny', 'gateway_required')
    connector = facts['actor'] == 'connector'
    if connector:
        if not facts['grantActive']:
            return result('deny', 'grant_revoked')
        if 'read' not in facts['capabilities']:
            return result('deny', 'read_not_granted')
        for project in facts['affectedProjectIds']:
            if (project is None and not facts['includeInbox']) or (project is not None and project not in facts['grantedProjectIds']):
                return result('deny', 'project_scope_denied')
    if facts['operation'].startswith('read_'):
        return result('allow')
    if facts['ownerReenable']:
        return result('deny', 'owner_required') if connector else result('allow')
    if facts['replayApplied']:
        if not facts['replayPayloadMatches']:
            return result('conflict', 'idempotency_payload_mismatch')
        return result('receipt_only')  # Never reapply old content after a user correction.
    if connector and not facts['sealedPlanValid']:
        return result('deny', 'invalid_effect_plan')
    if facts.get('entityIdCollision', False):
        return result('conflict', 'entity_id_conflict')
    if not facts['preconditionsMatch']:
        return result('conflict', 'revision_conflict')
    if not facts['projectImpactMatches']:
        return result('conflict', 'impact_conflict')
    reasons = []
    if facts['operation'].startswith('delete_'):
        reasons.append('deletion')
    if max(facts['taskCount'], facts['knownRunTaskCount']) > 1:
        reasons.append('multi_task')
    if connector and set(facts['changedFields']).intersection(facts['protectedFields']):
        reasons.append('protected_field')
    if connector and facts['operation'] in {'create_project', 'update_project'}:
        reasons.append('project_change')
    if facts['operation'] == 'update_recurrence':
        reasons.append('series_change')
    if not reasons and connector and 'routine_write' not in facts['capabilities']:
        if 'submit_proposals' not in facts['capabilities']:
            return result('deny', 'write_not_granted')
        reasons.append('proposal_only_grant')
    if reasons:
        if connector and 'submit_proposals' not in facts['capabilities']:
            return result('deny', 'proposal_not_granted')
        return result('proposal', *reasons)
    return result('allow')


def instant(value):
    return datetime.fromisoformat(value.replace('Z', '+00:00'))


def recurrence_vector(facts):
    mode = facts['mode']
    if mode == 'legacy_mapping':
        return 'legacy_unlinked'
    if mode == 'series_targets':
        if facts['scope'] == 'one_occurrence':
            return [facts['targetId']]
        return [t['id'] for t in facts['materialized'] if t['future'] and not t['completed'] and not t['protected']]
    if mode == 'resolve_local':
        wanted = datetime.fromisoformat(facts['local'])
        zone = ZoneInfo(facts['timeZoneId'])
        # Minute-resolution domain; includes historical skipped-day gaps without assuming one hour.
        for offset in range(3 * 24 * 60 + 1):
            local = wanted + timedelta(minutes=offset)
            candidates = []
            for fold in (0, 1):
                utc = local.replace(tzinfo=zone, fold=fold).astimezone(timezone.utc)
                if utc.astimezone(zone).replace(tzinfo=None) == local:
                    candidates.append(utc)
            if candidates:
                return min(candidates).strftime('%Y-%m-%dT%H:%M:%SZ')
        raise ValueError('Unresolved local interval in reference vector')
    base = date.fromisoformat(facts['completionDate'] if facts['anchor'] == 'completion' else facts['scheduledDate'])
    frequency = facts['frequency']
    if frequency in {'daily', 'weekly'}:
        return (base + timedelta(days=1 if frequency == 'daily' else 7)).isoformat()
    year, month = base.year, base.month
    if frequency == 'monthly':
        year, month = year + (month == 12), month % 12 + 1
    elif frequency == 'yearly':
        year += 1
    else:
        raise ValueError('Unknown recurrence frequency')
    desired_day = base.day if facts['anchor'] == 'completion' else facts['anchorDay']
    return date(year, month, min(desired_day, calendar.monthrange(year, month)[1])).isoformat()


def policy_vector(group, facts, policy):
    if group == 'authorization':
        return authorization_vector(facts)
    if group == 'field_protection':
        before = facts['before']
        protected, writer, allowed = before['protected'], before['lastWriterKind'], True
        if facts['transition'] == 'reenable':
            allowed = facts['actor'] == 'owner'
            if allowed:
                protected = False
        elif facts['transition'] == 'owner_correction':
            require(facts['actor'] == 'owner', 'Correction vector must be owner-derived')
            protected = protected or writer == 'assistant'
            writer = 'owner'
        elif facts['transition'] == 'proposal_accept':
            require(facts['actor'] == 'owner', 'Only owner reviews proposals')
            writer = 'assistant'
        return {'protected': protected, 'lastWriterKind': writer, 'allowed': allowed}
    if group == 'retention':
        now = instant(facts['now'])
        if facts['mode'] == 'cursor':
            return 'snapshot_required' if now >= instant(facts['issuedAt']) + timedelta(days=policy['cursorMaxAgeDays']) else 'allow'
        if not facts['sameId']:
            return 'identity_conflict'
        if facts['expectedRevision'] != facts['currentRevision']:
            return 'revision_conflict'
        if now >= instant(facts['deletedAt']) + timedelta(days=policy['trashDays']):
            return 'content_purged'
        return 'allow' if facts['parentLive'] else 'parent_deleted'
    if group == 'recurrence':
        return recurrence_vector(facts)
    if group == 'purge':
        output = json.dumps(facts['after'], sort_keys=True)
        return facts['deletedContent'] not in output and set(facts['scrubbedSurfaces']) == set(policy['plaintextPurgeScope'])
    if group == 'batch_run':
        if facts['committedInPlan'] not in {0, facts['atomicPlanEffects']}:
            return 'invalid_partial_plan'
        statuses = {r['status'] for r in facts['runGroups']}
        if 'awaiting_approval' in statuses:
            return 'awaiting_approval'
        if 'succeeded' in statuses and 'failed' in statuses:
            return 'partial'
        return 'succeeded' if statuses == {'succeeded'} else 'failed'
    raise ValueError('Unknown policy group: ' + group)


def main():
    spec = json.loads((CONTRACTS / 'openapi.draft.json').read_text())
    examples = json.loads((CONTRACTS / 'examples.draft.json').read_text())
    require(spec.get('x-status') in {'freeze-candidate-awaiting-independent-review', 'frozen'} and spec.get('x-not-deployable') is True,
            'Contract must be a reviewed candidate/frozen description, never a deployed-service claim')
    # All references must resolve locally. Validation needs no network or credentials.
    def inspect_refs(value):
        if isinstance(value, dict):
            if '$ref' in value:
                require(value['$ref'].startswith('#/components/schemas/'), 'Only local schema references allowed')
            for nested in value.values():
                inspect_refs(nested)
        elif isinstance(value, list):
            for nested in value:
                inspect_refs(nested)
    inspect_refs(spec)
    validate(spec)
    schemas = spec['components']['schemas']
    for schema in schemas.values():
        Draft202012Validator.check_schema(schema)
    checker = FormatChecker()

    # Empty lists match both page item schemas; a oneOf would reject valid no-work responses.
    proposal_response = spec['paths']['/v2/proposals']['get']['responses']['200']['content']['application/json']['schema']
    Draft202012Validator(
        {**proposal_response, 'components': spec['components']}, format_checker=checker
    ).validate({'items': [], 'nextPageToken': None})

    def validator(name):
        require(name in schemas, 'Unknown example schema: ' + name)
        return Draft202012Validator(
            {'$ref': '#/components/schemas/' + name, 'components': spec['components']},
            format_checker=checker)

    def check(name, value):
        validator(name).validate(value)

    cases = examples['schemaCases']
    require(len({case['id'] for case in cases}) == len(cases), 'Duplicate schema case IDs')
    for case in cases:
        errors = list(validator(case['schema']).iter_errors(case['value']))
        require((not errors) == case['valid'], 'Unexpected schema outcome: ' + case['id'])
        if case['valid'] and case['schema'] == 'ImportRecordEvidence':
            record = case['value']
            source = (ROOT / 'dev-vault-fixtures/next-v2-baseline' / record['sourceRelativePath']).resolve()
            source.relative_to((ROOT / 'dev-vault-fixtures/next-v2-baseline').resolve())
            raw = source.read_bytes()
            line = raw.decode().splitlines()[record['sourceLineNumber']]
            require(hashlib.sha256(raw).hexdigest() == record['sourceFileSha256'], 'Source-file hash mismatch')
            require(line == record['rawLine'], 'Raw source evidence changed')
            require(hashlib.sha256(line.encode()).hexdigest() == record['sourceLineSha256'], 'Line hash mismatch')

    scenarios = examples['scenarios']
    require(len({s['id'] for s in scenarios}) == len(scenarios), 'Duplicate scenario IDs')
    for case in scenarios:
        kind = case['kind']
        if kind in {'identical_retry', 'payload_mismatch'}:
            left, right = case['requests']
            check('MutationRequest', left)
            check('MutationRequest', right)
            require(left['mutationId'] == right['mutationId'], 'Replay must retain logical mutation ID')
            if kind == 'identical_retry':
                first, replay = case['receipts']
                check('MutationReceipt', first)
                check('MutationReceipt', replay)
                require(left == right and first == replay, 'Identical replay must reuse exact payload and receipt')
                require(first['beforeRevision'] == left['expectedRevision'], 'Receipt precondition mismatch')
                require(first['afterRevision'] == first['beforeRevision'] + 1, 'Example revision increment mismatch')
                require(first['entityId'] == left['entityId'] and first['mutationId'] == left['mutationId'],
                        'Receipt identity mismatch')
            else:
                check('MutationReceipt', case['originalReceipt'])
                check('PayloadMismatch', case['error'])
                require(left != right and case['error']['mutationId'] == left['mutationId'],
                        'Payload mismatch must retain the original key with changed payload')
        elif kind == 'stale_revision':
            check('MutationRequest', case['request'])
            check('Task', case['currentTask'])
            check('RevisionConflict', case['error'])
            require(case['request']['expectedRevision'] == case['error']['expectedRevision'], 'Conflict expected revision mismatch')
            require(case['currentTask']['revision'] == case['error']['currentRevision'] > case['request']['expectedRevision'],
                    'Stale revision example must be older than current task')
            require(case['request']['entityId'] == case['currentTask']['id'] == case['error']['entityId'],
                    'Conflict entity mismatch')
        elif kind == 'deleted_replay':
            check('MutationRequest', case['request'])
            check('ChangeEvent', case['tombstone'])
            check('EntityDeleted', case['error'])
            tombstone = case['tombstone']
            require(tombstone['kind'] == 'tombstone' and tombstone['record']['deletedAt'] is not None,
                    'Deletion example must retain a tombstone')
            require(tombstone['revision'] == tombstone['record']['revision'] == case['error']['deletedRevision'],
                    'Tombstone revision mismatch')
            require(case['request']['entityId'] == tombstone['entityId'] == case['error']['entityId'],
                    'Deleted replay entity mismatch')
        elif kind == 'cursor_expiry':
            check('OutboxEntry', case['pendingOutbox'])
            check('CursorExpired', case['error'])
            pages = case['pages']
            require(bool(pages), 'Recovery needs a stable snapshot')
            for index, page in enumerate(pages):
                check('SnapshotPage', page)
                require(page['snapshotId'] == pages[0]['snapshotId'], 'Snapshot cannot change between pages')
                last = index == len(pages) - 1
                require((page['nextPageToken'] is None) == last, 'Only final page ends pagination')
                require((page['resumeCursor'] is not None) == last, 'Only final page establishes resume cursor')
        else:
            raise ValueError('Unknown scenario: ' + kind)
    policy = spec['x-policy']
    required_policy = {
        'directClientDomainTableReads': False, 'directClientDomainTableWrites': False,
        'grantsApplicationEnforced': True, 'checkActiveGrantOnEveryCallAndReplay': True,
        'ownerCorrectionProtectsAssistantField': True, 'onlyOwnerMayReenable': True,
        'proposalApprovalUnprotectsField': False, 'trashDays': 30, 'syncDays': 90,
        'activeHistoryDays': 90, 'cursorMaxAgeDays': 90, 'reviewedBatchAtomic': True,
        'projectMoveRequiresBothScopes': True,
    }
    require(all(policy.get(k) == v for k, v in required_policy.items()), 'Selected policy metadata drifted')
    require(spec.get('security') == [{'SessionBearer': []}], 'Every operation needs verified bearer identity')
    required_operations = {
        'getProfile', 'listTasks', 'getTask', 'applyMutation', 'listChanges', 'readSnapshot',
        'createProject', 'updateProject', 'deleteProject', 'previewProjectDeletion',
        'createTaskSession', 'updateSession', 'deleteSession', 'listTaskSources', 'addTaskSource',
        'setTaskFieldProtection', 'createRecurrenceRule', 'updateFutureSeries',
        'prepareEffectPlan', 'applyEffectPlan', 'submitProposal', 'decideProposal',
        'authorizeConnection', 'updateConnectionGrant', 'revokeConnection', 'getConsentDetails',
        'startRun', 'reportRunOutcome', 'prepareRunEffects', 'configureRunSchedule',
        'listTrash', 'restoreTask', 'restoreProject', 'restoreSession', 'listTaskHistory',
        'previewLegacyImport', 'commitLegacyImport',
    }
    operation_ids = [o['operationId'] for path in spec['paths'].values() for o in path.values()]
    require(len(set(operation_ids)) == len(operation_ids), 'Duplicate operation IDs')
    require(required_operations.issubset(operation_ids), 'Required API surfaces missing')
    for path in spec['paths'].values():
        for operation in path.values():
            require(operation.get('security', spec['security']) == spec['security'], 'Operation bypasses verified identity')
    vectors = json.loads((CONTRACTS / 'policy-cases.json').read_text())
    policy_cases = vectors['cases']
    require(len({v['id'] for v in policy_cases}) == len(policy_cases), 'Duplicate policy vector IDs')
    require(set(vectors['requiredGroups']) == {v['group'] for v in policy_cases}, 'Policy group coverage incomplete')
    for case in policy_cases:
        actual = policy_vector(case['group'], case['input'], policy)
        require(actual == case['expected'], f"Policy vector mismatch: {case['id']}: {actual!r}")
    print(f'OpenAPI 3.1 valid; {len(schemas)} schemas; {len(cases)} positive/negative cases; '
          f'{len(scenarios)} scenario checks; {len(policy_cases)} reference policy vectors passed.')
    print('No service, native sync, authorization, or provider behavior was executed or accepted.')


if __name__ == '__main__':
    main()
