import unittest

from check_powersync_lab import EXPECTED_QUERY, validate_query


class SyntheticStreamAuthorizationTests(unittest.TestCase):
    def test_stream_requires_signed_clinic_and_staff_claims(self):
        validate_query(EXPECTED_QUERY)
        self.assertIn("auth.parameter('clinic_id')", EXPECTED_QUERY)
        self.assertIn("auth.user_id()", EXPECTED_QUERY)

    def test_broadened_or_unscoped_stream_is_rejected(self):
        unsafe_queries = (
            "SELECT id, fake_label, created_at FROM fake_events",
            "SELECT id, fake_label, created_at FROM fake_events WHERE owner_id = auth.user_id()",
            "SELECT id, fake_label, created_at FROM fake_events WHERE clinic_id = auth.parameter('clinic_id')",
            EXPECTED_QUERY + " OR 1=1",
            "SELECT * FROM fake_events WHERE clinic_id = auth.parameter('clinic_id') AND owner_id = auth.user_id()",
            "SELECT id, fake_label, created_at FROM patients WHERE clinic_id = auth.parameter('clinic_id') AND owner_id = auth.user_id()",
        )
        for query in unsafe_queries:
            with self.subTest(query=query):
                with self.assertRaises(AssertionError):
                    validate_query(query)


if __name__ == "__main__":
    unittest.main()
