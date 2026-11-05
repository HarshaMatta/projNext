import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from datetime import datetime, timedelta, timezone
import unittest
import next_progress as p
import gemini_queue as q

class QueueTests(unittest.TestCase):
    def setUp(self):
        self.now = datetime.now(timezone.utc)
        self.catalog = {'tasks': [dict(id='A', depends_on=[], resources=['r']), dict(id='B', depends_on=['A'], resources=['s']), dict(id='C', depends_on=[], resources=['r'])]}
        self.state = p.initial_state(self.catalog)
        self.policy = dict(priority=['B','A'], requested_model='gemini-3.8-flash', max_pending_reviews=2)
    def pick(self): return q.choose(self.catalog,self.state,self.policy,self.now)
    def test_dependency_ready(self): self.assertEqual(self.pick()['task']['id'],'A')
    def test_advances_after_acceptance(self):
        self.state['tasks']['A']['status']='done'
        self.assertEqual(self.pick()['task']['id'],'B')
    def test_other_worker_reserves_scope(self):
        self.state['tasks']['C'].update(status='in_review',owner='user:codex')
        self.assertEqual(self.pick()['action'],'pause')
    def test_live_claim_not_reassigned(self):
        self.state['tasks']['A'].update(status='in_progress',owner='user:codex',lease_until=p.stamp(self.now+timedelta(hours=1)))
        self.assertEqual(self.pick()['action'],'pause')
    def test_expired_gemini_requires_handoff(self):
        self.state['tasks']['C'].update(status='in_progress',owner='user:gemini-test',lease_until=p.stamp(self.now-timedelta(hours=1)))
        self.assertEqual(self.pick()['action'],'resume_or_handoff')
    def test_review_cap(self):
        for key in ['B','C']: self.state['tasks'][key].update(status='in_review',owner='user:gemini-test')
        self.assertEqual(self.pick()['reason'],'Review capacity reached')
    def test_stale_catalog(self):
        self.state['catalog_sha256']='stale'
        with self.assertRaises(ValueError): self.pick()
    def test_unknown_queue_id(self):
        self.policy['priority']=['Z']
        with self.assertRaises(ValueError): self.pick()
    def test_read_only(self):
        import copy
        before=copy.deepcopy(self.state)
        self.pick()
        self.assertEqual(self.state,before)
if __name__=='__main__': unittest.main()
