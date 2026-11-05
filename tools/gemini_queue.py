#!/usr/bin/env python3
"""Read-only Gemini assignment packets from the authoritative Next task state."""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import sys
import next_progress as progress

ROOT = Path(__file__).resolve().parents[1]
POLICY = ROOT / 'planning/next-v2/gemini-queue.json'


def choose(catalog, state, policy, now):
    progress.validate_catalog(catalog)
    if state['catalog_sha256'] != progress.catalog_digest(catalog):
        raise ValueError('Catalog mismatch: update checkout or reconcile catalog before dispatch')
    definitions = {t['id']: t for t in catalog['tasks']}
    if any(key not in definitions for key in policy['priority']):
        raise ValueError('Queue contains unknown task IDs')
    records = state['tasks']
    # Shared across machines: all workers in this lane use gemini- prefixed labels.
    owned = [(key, r) for key, r in records.items()
             if ':gemini-' in (r.get('owner') or '')]
    active = [key for key, r in owned if r['status'] in progress.ACTIVE]
    if active:
        return {'action': 'resume_or_handoff', 'tasks': active,
                'reason': 'Inspect owner/lease/branch. Do not take over a live claim or automatically reclaim expired work.'}
    reviews = [key for key, r in owned if r['status'] == 'in_review']
    if len(reviews) >= policy['max_pending_reviews']:
        return {'action': 'pause', 'reason': 'Review capacity reached', 'tasks': reviews}
    waiting = []
    for key in policy['priority']:
        r = records[key]
        if r['status'] != 'planned' or progress.live(r, now):
            continue
        task = definitions[key]
        deps = [d for d in task['depends_on'] if records[d]['status'] != 'done']
        conflicts = [other for other, rec in records.items() if other != key
                     and (progress.live(rec, now) or rec['status'] == 'in_review')
                     and set(task['resources']).intersection(definitions[other]['resources'])]
        if deps or conflicts:
            waiting.append({'task': key, 'dependencies': deps, 'reservations': conflicts})
            continue
        return {'action': 'claim_candidate', 'task': task,
                'requested_model': policy['requested_model'],
                'instructions': 'Read GEMINI.md. Create an isolated worktree, claim with a gemini- actor label, then implement. Selection is not a reservation; if claim fails refresh this queue. Return exact tested commit, acceptance evidence and PR.'}
    return {'action': 'pause', 'reason': 'No eligible unclaimed work; ask coordinator to replenish bounded tasks', 'waiting': waiting}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--state-file', type=Path, help='Offline snapshot for inspection only; never claim from stale state')
    args = parser.parse_args()
    catalog = json.loads(progress.CATALOG_PATH.read_text())
    policy = json.loads(POLICY.read_text())
    if args.state_file:
        state = json.loads(args.state_file.read_text())
    else:
        token = os.environ.get('GH_TOKEN') or os.environ.get('GITHUB_TOKEN')
        if not token:
            parser.error('Set GH_TOKEN/GITHUB_TOKEN through your credential manager for live state')
        _, _, state = progress.GitHub(token, progress.DEFAULT_REPO, progress.DEFAULT_BRANCH).snapshot()
    result = choose(catalog, state, policy, datetime.now(timezone.utc))
    result['state_revision'] = state['revision']
    result['offline_snapshot'] = bool(args.state_file)
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        # Do not print arbitrary HTTP response bodies or credential-bearing diagnostics.
        print(f'Queue unavailable ({type(error).__name__}); check credentials, catalog and state.', file=sys.stderr)
        sys.exit(1)
