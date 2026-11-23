import unittest

from check_powersync_lab import EXPECTED_QUERY, validate_query


class SyntheticPowerSyncStreamTests(unittest.TestCase):
    def test_stream_requires_signed_clinic_scope_device_and_role(self):
        validate_query(EXPECTED_QUERY)
        self.assertIn("auth.parameter('clinic_id')", EXPECTED_QUERY)
        self.assertIn("auth.parameter('scope') = 'clinic_sync:read'", EXPECTED_QUERY)
        self.assertIn("auth.parameter('device_id') IS NOT NULL", EXPECTED_QUERY)
        self.assertIn("'dentist'", EXPECTED_QUERY)
        self.assertNotIn("auth.user_id()", EXPECTED_QUERY)

    def test_unscoped_or_broadened_queries_are_rejected(self):
        unsafe = (
            "SELECT id, fake_name, fake_phone, created_at FROM fake_patients",
            EXPECTED_QUERY.replace("auth.parameter('clinic_id')", "clinic_id"),
            EXPECTED_QUERY.replace("auth.parameter('scope') = 'clinic_sync:read'", "true"),
            EXPECTED_QUERY.replace("auth.parameter('device_id') IS NOT NULL", "true"),
            EXPECTED_QUERY.replace("'reception')", "'reception', 'accountant')"),
            EXPECTED_QUERY + " OR 1=1",
            EXPECTED_QUERY.replace("fake_patients", "patients"),
        )
        for query in unsafe:
            with self.subTest(query=query):
                with self.assertRaises(AssertionError):
                    validate_query(query)


if __name__ == "__main__":
    unittest.main()
