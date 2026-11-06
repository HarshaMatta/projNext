#!/usr/bin/env python3
"""Exercise the production coordination protocol on a new synthetic GitHub branch.

Requires GH_TOKEN/GITHUB_TOKEN, or --gh-auth to read the existing gh credential
into memory. The branch is retained for independent review; it is never merged.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import subprocess
import sys
import threading
import urllib.error
import uuid

import next_progress as p


class RacingGitHub(p.GitHub):
    """Synchronize the first snapshot so both real writers start at one head."""
    def __init__(self, token, repo, branch, barrier):
        super().__init__(token, repo, branch)
        self.barrier = barrier
        self.first_parent = None
        self.ref_conflicts = 0

    def snapshot(self):
        snapshot = super().snapshot()
        if self.first_parent is None:
            self.first_parent = snapshot[0]
            self.barrier.wait(timeout=60)
        return snapshot

    def commit(self, parent, tree, state, event):
        try:
            return super().commit(parent, tree, state, event)
        except urllib.error.HTTPError as error:
            if error.code in {409, 422}:
                self.ref_conflicts += 1
            raise


class LostResponseGitHub(p.GitHub):
    """Lose only the response after a genuine successful remote ref update."""
    def __init__(self, token, repo, branch):
        super().__init__(token, repo, branch)
        self.commits = 0

    def commit(self, parent, tree, state, event):
        sha = super().commit(parent, tree, state, event)
        self.commits += 1
        if self.commits == 1:
            raise urllib.error.URLError('Synthetic response loss after real ref update')
        return sha


def event(task, actor, action='claim'):
    return dict(id=str(uuid.uuid4()), task=task, action=action, actor=actor,
                branch='codex/synthetic-smoke-work', next_action='Synthetic smoke assertion',
                note='Synthetic fixture; no product work', evidence=[], lease_hours=0.25)


def race(token, repo, branch, catalog, events):
    barrier = threading.Barrier(2)
    clients = [RacingGitHub(token, repo, branch, barrier) for _ in events]

    def attempt(pair):
        client, incoming = pair
        try:
            return {'result': 'committed', 'sha': p.publish(client, catalog, incoming)}
        except ValueError as error:
            return {'result': 'rejected', 'reason': str(error)}

    with ThreadPoolExecutor(max_workers=2) as pool:
        outcomes = list(pool.map(attempt, zip(clients, events)))
    assert clients[0].first_parent == clients[1].first_parent, 'Writers did not share a parent'
    assert sum(client.ref_conflicts for client in clients) >= 1, 'No remote ref conflict observed'
    return {'common_parent': clients[0].first_parent,
            'remote_ref_conflicts': sum(client.ref_conflicts for client in clients),
            'outcomes': outcomes}


def run(token, repo):
    started = datetime.now(timezone.utc)
    branch = 'codex/next-v2-smoke/' + started.strftime('%Y%m%dT%H%M%SZ-') + uuid.uuid4().hex[:12]
    client = p.GitHub(token, repo, branch)
    login = client.api('GET', '/user')['login']
    actors = [login + ':smoke-' + name for name in ('left', 'right')]
    catalog = {'tasks': [dict(id=key, title='Synthetic ' + key, depends_on=[], resources=[key])
                         for key in ('SAME', 'LEFT', 'RIGHT', 'STALE', 'LOST')]}
    state = p.initial_state(catalog)
    old_actor = login + ':smoke-expired'
    state['tasks']['STALE'].update(status='in_progress', owner=old_actor,
        branch='codex/synthetic-expired', lease_until=p.stamp(started - timedelta(hours=1)))
    source_sha = subprocess.check_output(['git', 'rev-parse', 'HEAD'], text=True).strip()
    tree = client.api('POST', client.prefix + '/git/trees', {'tree': [
        {'path': p.STATE_PATH, 'mode': '100644', 'type': 'blob', 'content': json.dumps(state)},
        {'path': 'coordination/next-v2/synthetic-catalog.json', 'mode': '100644', 'type': 'blob',
         'content': json.dumps(catalog)},
        {'path': 'coordination/next-v2/smoke-metadata.json', 'mode': '100644', 'type': 'blob',
         'content': json.dumps({'synthetic': True, 'source_sha': source_sha, 'started': p.stamp(started)})}
    ]})
    seed = client.api('POST', client.prefix + '/git/commits', {
        'message': 'Synthetic Next V2 coordination smoke fixture; never merge',
        'tree': tree['sha'], 'parents': []})
    client.api('POST', client.prefix + '/git/refs', {'ref': 'refs/heads/' + branch, 'sha': seed['sha']})
    # Print a recovery locator before assertions: failed runs remain inspectable too.
    print('Synthetic branch: https://github.com/' + repo + '/tree/' + branch, file=sys.stderr, flush=True)
    results = {'repo': repo, 'branch': branch, 'source_sha': source_sha,
               'python': sys.version.split()[0], 'started': p.stamp(started), 'seed': seed['sha']}

    same_events = [event('SAME', actor) for actor in actors]
    same = race(token, repo, branch, catalog, same_events)
    assert [o['result'] for o in same['outcomes']].count('committed') == 1, same
    rejection = next(o for o in same['outcomes'] if o['result'] == 'rejected')
    assert 'live claim' in rejection['reason'], rejection
    _, _, snapshot = client.snapshot()
    winner = next(e for e, o in zip(same_events, same['outcomes']) if o['result'] == 'committed')
    assert snapshot['tasks']['SAME']['owner'] == winner['actor']
    assert snapshot['revision'] == 1
    results['same_task'] = same

    independent = race(token, repo, branch, catalog, [event('LEFT', actors[0]), event('RIGHT', actors[1])])
    assert all(o['result'] == 'committed' for o in independent['outcomes']), independent
    _, _, snapshot = client.snapshot()
    assert snapshot['tasks']['LEFT']['owner'] == actors[0]
    assert snapshot['tasks']['RIGHT']['owner'] == actors[1]
    assert snapshot['revision'] == 3
    results['independent_tasks'] = independent

    takeover = p.publish(client, catalog, event('STALE', actors[0]))
    before, _, snapshot = client.snapshot()
    assert snapshot['tasks']['STALE']['owner'] == actors[0]
    try:
        p.publish(client, catalog, event('STALE', old_actor, 'note'))
    except ValueError as error:
        assert 'live claim owned' in str(error), str(error)
        results['stale_owner'] = {'takeover': takeover, 'rejection': str(error)}
    else:
        raise AssertionError('Expired owner unexpectedly wrote after takeover')
    after, _, _ = client.snapshot()
    assert after == before, 'Rejected owner changed the branch'

    lost_client = LostResponseGitHub(token, repo, branch)
    incoming = event('LOST', actors[1])
    lost_sha = p.publish(lost_client, catalog, incoming)
    assert lost_client.commits == 1, 'Response-loss retry duplicated a commit'
    head, _, snapshot = client.snapshot()
    assert snapshot['event_ids'].count(incoming['id']) == 1
    assert snapshot['revision'] == 5 and len(snapshot['event_ids']) == 5
    results['lost_response'] = {'sha': lost_sha, 'commits': lost_client.commits, 'event_count': 1}
    results.update(result='passed', final_head=head, final_revision=snapshot['revision'],
                   completed=p.stamp(datetime.now(timezone.utc)))
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo', default=p.DEFAULT_REPO)
    parser.add_argument('--gh-auth', action='store_true', help='Use the existing gh credential in memory')
    parser.add_argument('--output', type=Path, help='Write the non-secret JSON results to this file')
    args = parser.parse_args()
    token = os.environ.get('GH_TOKEN') or os.environ.get('GITHUB_TOKEN')
    if not token and args.gh_auth:
        token = subprocess.check_output(['gh', 'auth', 'token'], text=True).strip()
    if not token:
        parser.error('Set GH_TOKEN/GITHUB_TOKEN, or use --gh-auth with an authenticated gh session')
    results = run(token, args.repo)
    output = json.dumps(results, indent=2) + '\n'
    if args.output:
        args.output.write_text(output)
    print(output, end='')


if __name__ == '__main__':
    try:
        main()
    except urllib.error.HTTPError as error:
        print(f'GitHub HTTP {error.code}; no credential values printed.', file=sys.stderr)
        sys.exit(1)
    except (ValueError, AssertionError, OSError, urllib.error.URLError, subprocess.CalledProcessError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
