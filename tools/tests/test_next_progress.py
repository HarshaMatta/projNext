import copy
from datetime import datetime, timedelta, timezone
import importlib.util
import json
from pathlib import Path
import unittest
from unittest.mock import patch
import urllib.error

SPEC = importlib.util.spec_from_file_location('progress', Path(__file__).resolve().parents[1] / 'next_progress.py')
p = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(p)
NOW = datetime(2026, 11, 3, tzinfo=timezone.utc)


def event(action='claim', task='A', actor='person:agent', **kwargs):
    result = dict(id=f'{action}-{task}-{actor}', action=action, task=task, actor=actor,
                  branch='work/test', next_action='Run checks', note='Checkpoint',
                  evidence=[], lease_hours=4)
    result.update(kwargs)
    return result


class Transitions(unittest.TestCase):
    def setUp(self):
        self.catalog = {'tasks': [
            {'id': 'A', 'depends_on': [], 'resources': ['schema'], 'title': 'A'},
            {'id': 'B', 'depends_on': ['A'], 'resources': [], 'title': 'B'},
            {'id': 'C', 'depends_on': [], 'resources': ['schema'], 'title': 'C'},
            {'id': 'D', 'depends_on': [], 'resources': ['ui'], 'title': 'D'}]}
        self.state = p.initial_state(self.catalog)

    def apply(self, action='claim', **kwargs):
        self.state = p.transition(self.state, self.catalog, event(action, **kwargs), NOW)

    def test_catalog_is_valid(self):
        catalog = json.loads(p.CATALOG_PATH.read_text())
        p.validate_catalog(catalog)
        checklist = p.CATALOG_PATH.with_name('TASKS.md').read_text()
        headings = [line for line in checklist.splitlines() if line.startswith('## NX-')]
        self.assertEqual(headings, [f"## {task['id']} — {task['title']}" for task in catalog['tasks']])
        for item in catalog['tasks']:
            self.assertTrue(item['steps'])
            self.assertTrue(item['acceptance'])
            self.assertTrue(item['resources'])

    def test_invalid_dependencies(self):
        for change in ('missing', 'cycle', 'duplicate'):
            catalog = copy.deepcopy(self.catalog)
            if change == 'missing': catalog['tasks'][0]['depends_on'] = ['Z']
            if change == 'cycle': catalog['tasks'][0]['depends_on'] = ['B']
            if change == 'duplicate': catalog['tasks'].append(catalog['tasks'][0])
            with self.subTest(change=change), self.assertRaises(ValueError):
                p.validate_catalog(catalog)

    def test_claim_requires_dependencies(self):
        with self.assertRaisesRegex(ValueError, 'Unfinished dependencies'):
            self.apply(task='B')

    def test_claim_requires_handoff_and_branch(self):
        for field in ('branch', 'next_action'):
            with self.subTest(field=field), self.assertRaises(ValueError):
                self.apply(**{field: ''})

    def test_claim_cannot_be_stolen_or_reclaimed(self):
        self.apply()
        for actor in ('other:agent', 'person:agent'):
            with self.subTest(actor=actor), self.assertRaisesRegex(ValueError, 'live claim'):
                self.apply(actor=actor, id='new-' + actor)

    def test_resource_reservation_and_independent_task(self):
        self.apply()
        with self.assertRaisesRegex(ValueError, 'Resource reserved'):
            self.apply(task='C')
        self.apply(task='D', actor='other:agent')
        self.assertEqual(self.state['tasks']['D']['status'], 'claimed')

    def test_lease_takeover_rejects_old_owner(self):
        self.apply()
        later = NOW + timedelta(hours=5)
        self.state = p.transition(self.state, self.catalog, event(actor='other:agent'), later)
        with self.assertRaisesRegex(ValueError, 'live claim owned'):
            p.transition(self.state, self.catalog, event('note'), later)

    def test_lease_bounds_and_heartbeat(self):
        for hours in (0, 25):
            with self.assertRaises(ValueError): self.apply(lease_hours=hours)
        self.apply()
        self.state = p.transition(self.state, self.catalog, event('heartbeat'), NOW + timedelta(hours=1))
        self.assertEqual(p.date(self.state['tasks']['A']['lease_until']), NOW + timedelta(hours=5))

    def test_owner_and_expiry_required_for_progress(self):
        self.apply()
        with self.assertRaises(ValueError): self.apply('start', actor='other:agent')
        with self.assertRaises(ValueError):
            p.transition(self.state, self.catalog, event('start'), NOW + timedelta(hours=5))

    def test_block_release_and_handoff(self):
        self.apply()
        with self.assertRaises(ValueError): self.apply('block', note='')
        self.apply('block', note='Need build runner')
        self.assertEqual(self.state['tasks']['A']['blocker'], 'Need build runner')
        with self.assertRaises(ValueError): self.apply('release', next_action='')
        self.apply('release', next_action='Run native checks on branch')
        self.assertIsNone(self.state['tasks']['A']['owner'])
        self.assertEqual(self.state['tasks']['A']['next_action'], 'Run native checks on branch')
        self.apply(task='C')

    def test_review_reserves_resource_and_requires_evidence(self):
        self.apply()
        with self.assertRaises(ValueError): self.apply('review')
        self.apply('review', evidence=['https://example.org/pr/1'])
        with self.assertRaises(ValueError): self.apply(task='C')
        with self.assertRaises(ValueError): self.apply(actor='other:agent', id='takeover')
        with self.assertRaises(ValueError): self.apply('accept', evidence=['https://example.org/commit/1'])

    def test_releasing_blocked_task_reports_ready_without_obsolete_blocker(self):
        self.apply()
        self.apply('block', note='Runner unavailable')
        self.apply('release', next_action='Continue on the recorded branch')
        output = p.report(self.state, self.catalog)
        self.assertIn('A [planned] READY', output)
        self.assertNotIn('blocker: Runner unavailable', output)
        self.assertEqual(self.state['tasks']['A']['blocker'], '')
        self.assertEqual(self.state['tasks']['A']['next_action'], 'Continue on the recorded branch')

    def test_accept_unblocks_dependent(self):
        self.apply()
        self.apply('start')
        self.apply('review', evidence=['https://example.org/pr/1'])
        self.apply('accept', actor='reviewer:human', evidence=['https://example.org/commit/1'])
        self.assertEqual(self.state['tasks']['A']['status'], 'done')
        self.apply(task='B')

    def test_request_changes_preserves_evidence(self):
        self.apply()
        self.apply('review', evidence=['https://example.org/pr/1'])
        self.apply('request_changes', actor='reviewer:human', note='Fix conflict', evidence=['https://example.org/review/1'])
        self.assertEqual(self.state['tasks']['A']['status'], 'planned')
        self.assertIsNone(self.state['tasks']['A']['owner'])
        self.assertEqual(len(self.state['tasks']['A']['evidence']), 2)
        self.apply(actor='other:agent')

    def test_idempotency_and_pure_transition(self):
        before = copy.deepcopy(self.state)
        new = p.transition(self.state, self.catalog, event(), NOW)
        self.assertEqual(self.state, before)
        self.assertEqual(p.transition(new, self.catalog, event(), NOW), new)
        self.assertEqual(new['revision'], 1)

    def test_bad_evidence_and_catalog_fail_without_mutation(self):
        before = copy.deepcopy(self.state)
        with self.assertRaises(ValueError): self.apply(evidence=['file:///secret'])
        self.assertEqual(before, self.state)
        self.catalog['tasks'][0]['title'] = 'Changed'
        with self.assertRaisesRegex(ValueError, 'Catalog changed'): self.apply()

    def test_report_expired_and_waiting(self):
        self.apply()
        output = p.report(self.state, self.catalog)
        self.assertIn('waiting: A', output)
        self.assertIn('Done 0/4', output)


class RecoveryCatalogClaims(unittest.TestCase):
    def setUp(self):
        self.catalog = json.loads(p.CATALOG_PATH.read_text())
        self.state = p.initial_state(self.catalog)

    def complete(self, *tasks):
        for task in tasks:
            self.state['tasks'][task].update(status='done', lease_until=None)

    def claim(self, task):
        self.state = p.transition(self.state, self.catalog, event(task=task), NOW)
        self.assertEqual(self.state['tasks'][task]['status'], 'claimed')

    def test_migration_and_first_cross_client_proof_can_progress_with_ci_open(self):
        self.complete('NX-020')
        self.claim('NX-062')
        self.complete('NX-005', 'NX-006', 'NX-012', 'NX-013', 'NX-014', 'NX-022')
        self.claim('NX-060')
        self.claim('NX-071')
        with self.assertRaisesRegex(ValueError, 'Unfinished dependencies: NX-071'):
            self.claim('NX-072')
        self.complete('NX-071')
        self.claim('NX-072')
        with self.assertRaisesRegex(ValueError, 'Unfinished dependencies: NX-072'):
            self.claim('NX-073')
        self.complete('NX-072')
        self.claim('NX-061')
        self.claim('NX-073')

    def check_gates(self, target, gates):
        self.complete(*gates)
        for gate in gates:
            with self.subTest(target=target, missing=gate):
                self.state['tasks'][gate]['status'] = 'in_review'
                with self.assertRaisesRegex(ValueError, f'Unfinished dependencies: {gate}$'):
                    self.claim(target)
                self.complete(gate)
        self.claim(target)

    def test_pilot_requires_every_gate(self):
        self.check_gates('NX-052', ['NX-026', 'NX-031', 'NX-041', 'NX-043', 'NX-050',
                                    'NX-051', 'NX-060', 'NX-064', 'NX-065', 'NX-074'])

    def test_general_release_requires_pilot_and_release_candidate(self):
        self.check_gates('NX-053', ['NX-052', 'NX-070'])


class FakeGitHub:
    """Simulate an intervening successful writer or response loss at ref update."""
    def __init__(self, catalog, competitor=None, lose_response=False):
        self.catalog = catalog
        self.state = p.initial_state(catalog)
        self.competitor = competitor
        self.lose_response = lose_response
        self.head = 0
        self.commits = []

    def snapshot(self): return str(self.head), 'tree', copy.deepcopy(self.state)

    def commit(self, parent, tree, state, incoming):
        if self.competitor:
            self.state = p.transition(self.state, self.catalog, self.competitor, datetime.now(timezone.utc))
            self.competitor = None
            self.head += 1
        if parent != str(self.head):
            raise urllib.error.HTTPError('https://example.org', 422, 'not fast forward', {}, None)
        self.state = state
        self.head += 1
        self.commits.append(incoming)
        if self.lose_response:
            self.lose_response = False
            raise urllib.error.URLError('response lost after successful update')
        return str(self.head)


class Concurrency(unittest.TestCase):
    def setUp(self):
        self.catalog = {'tasks': [dict(id=x, depends_on=[], resources=[x], title=x) for x in ('A', 'B')]}
        self.patch = patch.object(p.time, 'sleep')
        self.patch.start()
        self.addCleanup(self.patch.stop)

    def test_simultaneous_same_task_only_one_owner(self):
        client = FakeGitHub(self.catalog, competitor=event(actor='winner:agent'))
        with self.assertRaisesRegex(ValueError, 'live claim'):
            p.publish(client, self.catalog, event(actor='loser:agent'))
        self.assertEqual(client.state['tasks']['A']['owner'], 'winner:agent')

    def test_simultaneous_different_tasks_preserve_both_updates(self):
        client = FakeGitHub(self.catalog, competitor=event(task='B', actor='other:agent'))
        p.publish(client, self.catalog, event())
        self.assertEqual(client.state['revision'], 2)
        self.assertEqual(client.state['tasks']['A']['owner'], 'person:agent')
        self.assertEqual(client.state['tasks']['B']['owner'], 'other:agent')
        self.assertEqual(client.commits[0]['revision'], 2)

    def test_response_lost_after_commit_does_not_duplicate(self):
        client = FakeGitHub(self.catalog, lose_response=True)
        self.assertEqual(p.publish(client, self.catalog, event()), '1')
        self.assertEqual(len(client.commits), 1)
        self.assertEqual(client.state['revision'], 1)

    def test_permission_error_does_not_retry(self):
        client = FakeGitHub(self.catalog)
        with patch.object(client, 'commit', side_effect=urllib.error.HTTPError('https://example.org', 403, 'denied', {}, None)) as commit:
            with self.assertRaises(urllib.error.HTTPError): p.publish(client, self.catalog, event())
            self.assertEqual(commit.call_count, 1)


if __name__ == '__main__': unittest.main()
