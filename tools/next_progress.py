#!/usr/bin/env python3
"""Shared Next V2 progress. GitHub fast-forward commits serialize all state transitions."""
import argparse
import copy
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

ROOT = Path(__file__).resolve().parents[1]
CATALOG_PATH = ROOT / 'planning/next-v2/tasks.json'
STATE_PATH = 'coordination/next-v2/state.json'
DEFAULT_REPO = 'HarshaMatta/projNext'
DEFAULT_BRANCH = 'coordination/next-v2'
ACTIVE = {'claimed', 'in_progress', 'blocked'}


def stamp(value):
    return value.astimezone(timezone.utc).isoformat().replace('+00:00', 'Z')


def date(value):
    return datetime.fromisoformat(value.replace('Z', '+00:00'))


def catalog_digest(catalog):
    return hashlib.sha256(json.dumps(catalog, sort_keys=True).encode()).hexdigest()


def validate_catalog(catalog):
    tasks = catalog['tasks']
    ids = [t['id'] for t in tasks]
    if len(ids) != len(set(ids)):
        raise ValueError('Duplicate task IDs')
    by_id = {t['id']: t for t in tasks}
    visiting, seen = set(), set()
    def visit(key):
        if key in visiting:
            raise ValueError('Dependency cycle: ' + key)
        if key in seen:
            return
        visiting.add(key)
        for dep in by_id[key]['depends_on']:
            if dep not in by_id:
                raise ValueError('Missing dependency: ' + dep)
            visit(dep)
        visiting.remove(key)
        seen.add(key)
    for key in ids:
        visit(key)


def initial_state(catalog):
    validate_catalog(catalog)
    return {'schema_version': 1, 'catalog_sha256': catalog_digest(catalog),
            'revision': 0, 'event_ids': [], 'tasks': {
                t['id']: {'status': 'planned', 'owner': None, 'lease_until': None,
                          'branch': None, 'next_action': '', 'blocker': '',
                          'evidence': [], 'updated_at': None, 'reviewer': None}
                for t in catalog['tasks']}}


def live(record, now):
    return bool(record.get('lease_until') and date(record['lease_until']) > now)


def transition(state, catalog, event, now):
    """Pure validated transition; retried against fresh state after concurrent writes."""
    if state['catalog_sha256'] != catalog_digest(catalog):
        raise ValueError('Catalog changed: coordinator must reconcile the live catalog before writes')
    if event['id'] in state['event_ids']:
        return state
    result = copy.deepcopy(state)
    definitions = {t['id']: t for t in catalog['tasks']}
    key, action, actor = event['task'], event['action'], event['actor']
    if key not in definitions:
        raise ValueError('Unknown task: ' + key)
    record = result['tasks'][key]
    if action == 'claim':
        if record['status'] in {'done', 'in_review'}:
            raise ValueError('Task is done or awaiting review; request changes before claiming')
        if live(record, now):
            raise ValueError('Task already has a live claim, including your own; use heartbeat')
        unfinished = [d for d in definitions[key]['depends_on'] if state['tasks'][d]['status'] != 'done']
        if unfinished:
            raise ValueError('Unfinished dependencies: ' + ', '.join(unfinished))
        resources = set(definitions[key]['resources'])
        for other, item in state['tasks'].items():
            if other == key:
                continue
            # A PR awaiting review still reserves its scope to prevent conflicting implementations.
            if live(item, now) or item['status'] == 'in_review':
                shared = resources.intersection(definitions[other]['resources'])
                if shared:
                    raise ValueError('Resource reserved by ' + other + ': ' + ', '.join(sorted(shared)))
        if not event.get('branch') or not event.get('next_action'):
            raise ValueError('Claim requires --branch and --next')
        record.update(status='claimed', owner=actor, branch=event['branch'], blocker='', reviewer=None)
    elif action in {'accept', 'request_changes'}:
        if record['status'] != 'in_review':
            raise ValueError('Only an in-review task can receive a review decision')
        if record['owner'] == actor:
            raise ValueError('A separate contributor identity must review this task')
        if not event.get('evidence') or not event.get('note'):
            raise ValueError('Review requires --evidence and --note')
        if action == 'accept':
            unfinished = [d for d in definitions[key]['depends_on'] if state['tasks'][d]['status'] != 'done']
            if unfinished:
                raise ValueError('Cannot accept with unfinished dependencies')
            record.update(status='done', reviewer=actor, lease_until=None, blocker='')
        else:
            record.update(status='planned', reviewer=actor, lease_until=None, owner=None)
            record['next_action'] = event['note']
    else:
        if record['owner'] != actor or not live(record, now) or record['status'] not in ACTIVE:
            raise ValueError('A live claim owned by this identity is required')
        if action == 'start':
            record.update(status='in_progress', blocker='')
        elif action == 'block':
            if not event.get('note'):
                raise ValueError('Block requires --note describing the blocker')
            record.update(status='blocked', blocker=event['note'])
        elif action == 'review':
            if not event.get('evidence') or not event.get('next_action'):
                raise ValueError('Review submission requires --evidence and --next')
            record.update(status='in_review', lease_until=None, blocker='')
        elif action == 'release':
            if not event.get('next_action'):
                raise ValueError('Release requires --next handoff instructions')
            record.update(status='planned', lease_until=None, owner=None, blocker='')
        elif action not in {'heartbeat', 'note'}:
            raise ValueError('Unknown action')
    if action in {'claim', 'start', 'heartbeat', 'note', 'block'}:
        hours = event.get('lease_hours', 4)
        if not 0.25 <= hours <= 24:
            raise ValueError('Lease must be between 0.25 and 24 hours')
        record['lease_until'] = stamp(now + timedelta(hours=hours))
    if event.get('next_action'):
        record['next_action'] = event['next_action']
    for link in event.get('evidence', []):
        if not link.startswith('https://'):
            raise ValueError('Evidence must be an HTTPS PR, commit, CI, or artifact link')
        if link not in record['evidence']:
            record['evidence'].append(link)
    record['updated_at'] = stamp(now)
    result['revision'] += 1
    result['event_ids'].append(event['id'])
    return result


class GitHub:
    def __init__(self, token, repo, branch):
        self.token, self.repo, self.branch = token, repo, branch

    def api(self, method, path, payload=None):
        body = json.dumps(payload).encode() if payload is not None else None
        req = urllib.request.Request('https://api.github.com' + path, data=body, method=method,
            headers={'Authorization': 'Bearer ' + self.token, 'Accept': 'application/vnd.github+json',
                     'Content-Type': 'application/json', 'User-Agent': 'next-progress',
                     'X-GitHub-Api-Version': '2022-11-28'})
        with urllib.request.urlopen(req, timeout=30) as response:
            return json.load(response)

    @property
    def prefix(self):
        return '/repos/' + self.repo

    def snapshot(self):
        ref = self.api('GET', self.prefix + '/git/ref/heads/' + urllib.parse.quote(self.branch, safe='/'))
        sha = ref['object']['sha']
        commit = self.api('GET', self.prefix + '/git/commits/' + sha)
        data = self.api('GET', self.prefix + '/contents/' + STATE_PATH + '?ref=' + sha)
        import base64
        return sha, commit['tree']['sha'], json.loads(base64.b64decode(data['content']))

    def commit(self, parent, tree, state, event):
        entries = [{'path': STATE_PATH, 'mode': '100644', 'type': 'blob',
                    'content': json.dumps(state, indent=2) + '\n'},
                   {'path': 'coordination/next-v2/events/' + event['id'] + '.json',
                    'mode': '100644', 'type': 'blob', 'content': json.dumps(event, indent=2) + '\n'}]
        new_tree = self.api('POST', self.prefix + '/git/trees', {'base_tree': tree, 'tree': entries})
        commit = self.api('POST', self.prefix + '/git/commits', {
            'message': f"progress: {event['task']} {event['action']} by {event['actor']}",
            'tree': new_tree['sha'], 'parents': [parent]})
        # Never force. Divergent concurrent commits cannot both fast-forward this ref.
        self.api('PATCH', self.prefix + '/git/refs/heads/' + urllib.parse.quote(self.branch, safe='/'),
                 {'sha': commit['sha'], 'force': False})
        return commit['sha']


def publish(client, catalog, event, attempts=5):
    for attempt in range(attempts):
        parent, tree, state = client.snapshot()
        if event['id'] in state['event_ids']:
            return parent  # Prior request committed but its network response was lost.
        now = datetime.now(timezone.utc)
        proposed = transition(state, catalog, event, now)
        attempt_event = dict(event, timestamp=stamp(now), revision=proposed['revision'])
        try:
            return client.commit(parent, tree, proposed, attempt_event)
        except urllib.error.HTTPError as error:
            if error.code not in {409, 422, 500, 502, 503, 504}:
                raise
        except (urllib.error.URLError, TimeoutError):
            pass
        time.sleep(min(0.2 * (attempt + 1), 1))
    raise ValueError('Could not confirm commit after concurrent/network failures; inspect status/log before retrying')


def report(state, catalog):
    now = datetime.now(timezone.utc)
    counts = {}
    for item in state['tasks'].values():
        counts[item['status']] = counts.get(item['status'], 0) + 1
    lines = [f"Next V2 — revision {state['revision']}",
             f"Done {counts.get('done', 0)}/{len(state['tasks'])}; counts are not effort estimates.",
             ' | '.join(f'{k}: {v}' for k,v in sorted(counts.items())), '']
    for task in catalog['tasks']:
        item = state['tasks'][task['id']]
        deps = [d for d in task['depends_on'] if state['tasks'][d]['status'] != 'done']
        occupied = [other['id'] for other in catalog['tasks'] if other['id'] != task['id']
                    and set(task['resources']).intersection(other['resources'])
                    and (live(state['tasks'][other['id']], now) or state['tasks'][other['id']]['status'] == 'in_review')]
        expired = item['status'] in ACTIVE and not live(item, now)
        readiness = 'READY' if item['status'] == 'planned' and not deps and not occupied else ''
        lines.append(f"{task['id']} [{item['status']}] {readiness}{' CLAIM EXPIRED' if expired else ''} {task['title']}")
        lines.append(f"  owner={item['owner'] or 'unassigned'} lease={item['lease_until'] or '-'} branch={item['branch'] or '-'}")
        if deps: lines.append('  waiting: ' + ', '.join(deps))
        if occupied: lines.append('  reserved by: ' + ', '.join(occupied))
        if item['blocker']: lines.append('  blocker: ' + item['blocker'])
        if item['next_action']: lines.append('  next: ' + item['next_action'])
        for evidence in item['evidence']: lines.append('  evidence: ' + evidence)
    return '\n'.join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['status','log','claim','start','heartbeat','note','block','release','review','accept','request_changes'])
    parser.add_argument('task', nargs='?')
    parser.add_argument('--repo', default=DEFAULT_REPO)
    parser.add_argument('--state-branch', default=DEFAULT_BRANCH)
    parser.add_argument('--agent', default='human', help='Distinct identity within the authenticated GitHub operator; not an authorization boundary')
    parser.add_argument('--branch', help='Feature branch for this work')
    parser.add_argument('--next', dest='next_action', default='')
    parser.add_argument('--note', default='')
    parser.add_argument('--evidence', action='append', default=[])
    parser.add_argument('--lease-hours', type=float, default=4)
    parser.add_argument('--json', action='store_true')
    args = parser.parse_args()
    token = os.environ.get('GH_TOKEN') or os.environ.get('GITHUB_TOKEN')
    if not token:
        parser.error('Set GH_TOKEN or GITHUB_TOKEN through your credential manager')
    catalog = json.loads(CATALOG_PATH.read_text())
    validate_catalog(catalog)
    client = GitHub(token, args.repo, args.state_branch)
    if args.action == 'status':
        _, _, state = client.snapshot()
        if state['catalog_sha256'] != catalog_digest(catalog):
            raise ValueError('Catalog mismatch: update your checkout or reconcile the catalog')
        print(json.dumps(state, indent=2) if args.json else report(state, catalog))
        return
    if args.action == 'log':
        _, tree_sha, _ = client.snapshot()
        tree = client.api('GET', client.prefix + '/git/trees/' + tree_sha + '?recursive=1')
        if tree.get('truncated'):
            raise ValueError('Tree truncated; use the GitHub events directory for full history')
        import base64
        events=[]
        for entry in tree['tree']:
            if entry['path'].startswith('coordination/next-v2/events/') and entry['path'].endswith('.json'):
                blob = client.api('GET', client.prefix + '/git/blobs/' + entry['sha'])
                event = json.loads(base64.b64decode(blob['content']))
                if not args.task or event['task'] == args.task: events.append(event)
        print(json.dumps(sorted(events, key=lambda x:x['revision']), indent=2))
        return
    if not args.task:
        parser.error('A task ID is required')
    login = client.api('GET', '/user')['login']
    event = {'id': str(uuid.uuid4()), 'task': args.task, 'action': args.action,
             'actor': login + ':' + args.agent, 'branch': args.branch,
             'next_action': args.next_action, 'note': args.note,
             'evidence': args.evidence, 'lease_hours': args.lease_hours}
    sha = publish(client, catalog, event)
    print('Recorded: https://github.com/' + args.repo + '/commit/' + sha)


if __name__ == '__main__':
    try:
        main()
    except urllib.error.HTTPError as error:
        print(f'GitHub HTTP {error.code}; check permissions and branch state. No token printed.', file=sys.stderr)
        sys.exit(1)
    except (ValueError, KeyError, OSError, urllib.error.URLError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
