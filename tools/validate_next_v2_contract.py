#!/usr/bin/env python3
"""Validate unaccepted NX-005 schemas and example consistency; never calls a service.

Install planning/next-v2/contracts/requirements-validation.txt in an isolated environment.
These checks prove schema shape and example coherence, not server behavior or acceptance.
"""
import hashlib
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


def main():
    spec = json.loads((CONTRACTS / 'openapi.draft.json').read_text())
    examples = json.loads((CONTRACTS / 'examples.draft.json').read_text())
    require(spec.get('x-status') == 'unaccepted-partial-draft' and spec.get('x-not-deployable') is True,
            'Draft must not be mistaken for an accepted deployable service contract')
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
    print(f'OpenAPI 3.1 valid; {len(schemas)} schemas; {len(cases)} positive/negative cases; '
          f'{len(scenarios)} scenario consistency checks passed.')
    print('No service, native sync, authorization, or provider behavior was executed or accepted.')


if __name__ == '__main__':
    main()
