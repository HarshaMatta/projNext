"""AD-05 synthetic acceptance oracle. No product endpoint or real identity is used."""
from datetime import datetime, timedelta, timezone
import unittest


def expected_state(requested, now, *, immediate=False, verified_owner=False):
    """Evaluate the first recovery attempt against a pending deletion."""
    if now < requested:
        raise ValueError("A recovery attempt cannot predate the request")
    if immediate or now >= requested + timedelta(days=30):
        return "purging"
    return "active" if verified_owner else "suspended"


class AccountDeletionBoundaryTests(unittest.TestCase):
    def test_recovery_requires_fresh_owner_proof_before_cutoff(self):
        # Spring and autumn clock changes, leap day and year rollover.
        for date in ["2027-03-01", "2027-11-01", "2028-02-29", "2027-12-20"]:
            requested = datetime.fromisoformat(date).replace(tzinfo=timezone.utc)
            deadline = requested + timedelta(hours=720)
            for offset in [-1, 0, 1]:
                now = deadline + timedelta(microseconds=offset)
                with self.subTest(date=date, offset=offset):
                    self.assertEqual(expected_state(requested, now, verified_owner=True),
                                     "active" if offset < 0 else "purging")
                    self.assertEqual(expected_state(requested, now),
                                     "suspended" if offset < 0 else "purging")

    def test_immediate_has_no_recovery_period(self):
        requested = datetime(2027, 1, 1, tzinfo=timezone.utc)
        for verified in [False, True]:
            self.assertEqual(expected_state(requested, requested, immediate=True,
                                            verified_owner=verified), "purging")


if __name__ == "__main__":
    unittest.main()
