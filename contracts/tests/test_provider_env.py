import unittest

from provider_env import REQUIRED, issues


class ProviderEnvironmentTest(unittest.TestCase):
    def test_reports_missing_names_for_each_probe(self):
        for provider, required in REQUIRED.items():
            with self.subTest(provider=provider):
                self.assertEqual(
                    issues(provider, {}),
                    [f"Missing {name} in the m0-providers environment" for name in required],
                )

    def test_rejects_malformed_endpoint_without_showing_its_value(self):
        for url in ("http://example.test", "https://secret@example.test", "https://example.test?key=secret",
                    "https://example.test:wrong", "https://example.test:0", "https://example.test #bad"):
            with self.subTest(url=url):
                environment = dict.fromkeys(REQUIRED["model"], "example-value")
                environment["TRIP_MODEL_ENDPOINT"] = url
                errors = issues("model", environment)
                self.assertEqual(len(errors), 1)
                self.assertIn("TRIP_MODEL_ENDPOINT", errors[0])
                self.assertNotIn(url, errors[0])

    def test_accepts_configured_https_endpoints(self):
        for provider, endpoint in (("model", "TRIP_MODEL_ENDPOINT"), ("storage", "TRIP_S3_ENDPOINT")):
            with self.subTest(provider=provider):
                environment = dict.fromkeys(REQUIRED[provider], "example-value")
                environment[endpoint] = "https://example.test/v1/check"
                self.assertEqual(issues(provider, environment), [])
