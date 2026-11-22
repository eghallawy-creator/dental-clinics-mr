import unittest

from check_powersync_lab import EXPECTED_QUERY, validate_query


class SyntheticStreamAuthorizationTests(unittest.TestCase):
    def test_stream_requires_signed_clinic_and_role_claims(self):
        validate_query(EXPECTED_QUERY)
        self.assertIn("auth.parameter('clinic_id')", EXPECTED_QUERY)
        self.assertIn("auth.parameter('role')", EXPECTED_QUERY)
        self.assertIn("auth.parameter('scope') = 'sync'", EXPECTED_QUERY)
        self.assertIn("'dentist'", EXPECTED_QUERY)
        self.assertNotIn("auth.user_id()", EXPECTED_QUERY)

    def test_broadened_or_unscoped_stream_is_rejected(self):
        unsafe_queries = (
            "SELECT id, fake_name, fake_phone, created_at FROM fake_patients",
            "SELECT id, fake_name, fake_phone, created_at FROM fake_patients WHERE clinic_id = auth.parameter('clinic_id')",
            "SELECT id, fake_name, fake_phone, created_at FROM fake_patients WHERE auth.parameter('role') IN ('owner', 'dentist')",
            EXPECTED_QUERY + " OR 1=1",
            "SELECT * FROM fake_patients WHERE clinic_id = auth.parameter('clinic_id') AND auth.parameter('role') IN ('owner', 'dentist', 'assistant', 'reception')",
            "SELECT id, fake_name, fake_phone, created_at FROM patients WHERE clinic_id = auth.parameter('clinic_id') AND auth.parameter('role') IN ('owner', 'dentist', 'assistant', 'reception')",
            EXPECTED_QUERY.replace("'reception')", "'reception', 'accountant')"),
        )
        for query in unsafe_queries:
            with self.subTest(query=query):
                with self.assertRaises(AssertionError):
                    validate_query(query)


if __name__ == "__main__":
    unittest.main()
