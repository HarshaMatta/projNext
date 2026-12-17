import contextlib
from datetime import datetime, timedelta, timezone
import hashlib
import io
import unittest

from tools import next_signing_preflight as preflight


class SigningPreflightTests(unittest.TestCase):
    def setUp(self):
        self.now = datetime(2026, 12, 15, tzinfo=timezone.utc)
        self.cert = b"fixture certificate"
        self.digest = hashlib.sha1(self.cert).hexdigest().upper()
        self.profile = {
            "TeamIdentifier": ["TEAM"],
            "ApplicationIdentifierPrefix": ["PREFIX"],
            "Platform": ["iOS"],
            "ExpirationDate": self.now + timedelta(days=1),
            "DeveloperCertificates": [self.cert],
            "ProvisionedDevices": ["DEVICE"],
            "Entitlements": {
                "application-identifier": "PREFIX." + preflight.APP,
                "get-task-allow": True,
                preflight.GROUP_KEY: [preflight.GROUP],
                preflight.APPLE_KEY: ["Default"],
            },
        }

    def eligibility(self, mode="development", device="device", ids=None):
        return preflight.can_sign(self.profile, preflight.APP, "iOS", "TEAM", mode,
                                  device, {self.digest} if ids is None else ids, self.now)

    def test_development_requires_profile_device_identity_and_entitlements(self):
        self.assertEqual(self.eligibility(), [])
        self.assertEqual(self.eligibility(device="elsewhere", ids=set()),
                         ["device absent from profile", "no matching local signing identity"])
        self.profile["Entitlements"].pop(preflight.GROUP_KEY)
        self.profile["Entitlements"].pop(preflight.APPLE_KEY)
        self.assertEqual(self.eligibility(), ["App Group missing", "Sign in with Apple missing"])

    def test_ios_distribution_excludes_development_and_enterprise_profiles(self):
        self.assertIsNone(self.eligibility(mode="distribution"))
        self.profile.pop("ProvisionedDevices")
        self.profile["Entitlements"]["get-task-allow"] = False
        self.assertEqual(self.eligibility(mode="distribution"), [])
        self.profile["ProvisionsAllDevices"] = True
        self.assertIsNone(self.eligibility(mode="distribution"))

    def test_expired_or_unrelated_profiles_cannot_pass(self):
        self.profile["ExpirationDate"] = self.now
        self.assertEqual(self.eligibility(), ["expired"])
        self.profile["TeamIdentifier"] = ["OTHER"]
        self.assertIsNone(self.eligibility())

    def test_identity_parser_excludes_invalid_unrecognized_identities(self):
        valid = "A" * 40
        unrelated = "B" * 40
        data = f'1) {valid} "Apple Development: Private Name"\n2) {unrelated} "Developer ID Application: Private Name"'
        self.assertEqual(preflight.identities(data.encode()), {"development": {valid}, "distribution": set()})

    def test_public_configuration_never_prints_values(self):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            report = preflight.Report()
            preflight.public_settings(report, "https://example.invalid", "sb_publishable_privatefixture", "Archive")
            preflight.public_settings(report, "https://example.invalid", "secret-token-fixture", "Archive")
        self.assertEqual(report.failures, 1)
        for value in ("example.invalid", "privatefixture", "secret-token-fixture"):
            self.assertNotIn(value, output.getvalue())
