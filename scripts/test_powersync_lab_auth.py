import base64
import hashlib
import hmac
import json
import unittest

from check_powersync_lab import EXPECTED_QUERY, validate_query
from generate_powersync_lab_token import issue_fake_lab_token

TEST_KEY = "FAKE-UNIT-TEST-KEY-NOT-FOR-PRODUCTION-0000001"


def decode(data: str) -> dict:
    return json.loads(base64.urlsafe_b64decode(data + ("=" * (-len(data) % 4))))


class SyntheticSecurityTests(unittest.TestCase):
    def test_signed_token_is_short_lived_and_isolated(self):
        for subject in ("fake-clinic-a", "fake-clinic-b"):
            token = issue_fake_lab_token(subject, TEST_KEY, now=1000)
            head, payload, signature = token.split(".")
            self.assertEqual(decode(head)["alg"], "HS256")
            self.assertEqual(decode(payload)["sub"], subject)
            self.assertEqual(decode(payload)["aud"], "authenticated")
            self.assertEqual(decode(payload)["exp"] - decode(payload)["iat"], 300)
            expected = hmac.new(
                TEST_KEY.encode(), f"{head}.{payload}".encode(), hashlib.sha256
            ).digest()
            self.assertTrue(hmac.compare_digest(
                base64.urlsafe_b64decode(signature + ("=" * (-len(signature) % 4))),
                expected,
            ))

    def test_no_real_subject_or_placeholder_key(self):
        for invalid in ("real-clinic-1", "", "fake-clinic-c"):
            with self.assertRaises(ValueError):
                issue_fake_lab_token(invalid, TEST_KEY)
        with self.assertRaises(ValueError):
            issue_fake_lab_token("fake-clinic-a", "REPLACE_WITH_A_KEY")
        with self.assertRaises(ValueError):
            issue_fake_lab_token("fake-clinic-a", "short")

    def test_broadened_stream_is_rejected(self):
        validate_query(EXPECTED_QUERY)
        for unsafe in (
            "SELECT id, fake_label, created_at FROM fake_events",
            EXPECTED_QUERY + " OR 1=1",
            "SELECT * FROM fake_events WHERE owner_id = auth.user_id()",
            "SELECT id, fake_label, created_at FROM patients WHERE owner_id = auth.user_id()",
        ):
            with self.assertRaises(AssertionError):
                validate_query(unsafe)


if __name__ == "__main__":
    unittest.main()
