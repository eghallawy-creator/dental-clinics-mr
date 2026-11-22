"""Static safety checks for the non-deployable production reference.

These checks do not validate a live host, TLS certificate, PostgreSQL, KMS,
backup repository, tenant isolation or clinical workflow.
"""
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
PRODUCTION = ROOT / "infra" / "production"
CADDY = PRODUCTION / "Caddyfile.example"
README = PRODUCTION / "README.md"
LAUNCH_GATES = ROOT / "docs" / "PRODUCTION_LAUNCH_GATES.md"
HOST_RUNBOOK = PRODUCTION / "UBUNTU_24_04_HOST_RUNBOOK.md"
HOST_PREFLIGHT = PRODUCTION / "host_preflight.py"
UAT_PLAN = ROOT / "docs" / "PILOT_UAT_TEST_PLAN.md"
PRIVACY_TEMPLATE = ROOT / "docs" / "PRIVACY_IMPACT_ASSESSMENT_TEMPLATE.md"
RELEASE_RUNBOOK = PRODUCTION / "RELEASE_AND_ROLLBACK_RUNBOOK.md"


class ProductionReferenceSafetyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.caddy = CADDY.read_text(encoding="utf-8")
        cls.readme = README.read_text(encoding="utf-8")
        cls.gates = LAUNCH_GATES.read_text(encoding="utf-8")
        cls.host = HOST_RUNBOOK.read_text(encoding="utf-8")
        cls.preflight = HOST_PREFLIGHT.read_text(encoding="utf-8")
        cls.uat = UAT_PLAN.read_text(encoding="utf-8")
        cls.privacy = PRIVACY_TEMPLATE.read_text(encoding="utf-8")
        cls.release = RELEASE_RUNBOOK.read_text(encoding="utf-8")

    def test_caddy_proxies_only_to_private_api_service(self):
        proxy_lines = re.findall(r"(?m)^[ \t]*reverse_proxy[ \t]+([^ \t\r\n]+)[ \t]*$", self.caddy)
        self.assertEqual(proxy_lines, ["api:8080"])
        self.assertNotRegex(self.caddy, r"(?m)^[ \t]*(?:bind|listen)[ \t]+0\.0\.0\.0")
        self.assertNotIn("tls_insecure_skip_verify", self.caddy)

    def test_caddy_reference_does_not_enable_access_logs(self):
        self.assertNotRegex(self.caddy, r"(?m)^[ \t]*log(?:[ \t]|\{)")
        self.assertIn("Do not enable access logging", self.caddy)

    def test_caddy_security_headers_are_present(self):
        for header in (
            "Strict-Transport-Security",
            "X-Content-Type-Options",
            "Referrer-Policy",
            "X-Frame-Options",
        ):
            with self.subTest(header=header):
                self.assertIn(header, self.caddy)

    def test_production_is_explicitly_not_deployable(self):
        self.assertIn("not deployable yet", self.readme.lower())
        self.assertIn("Do not use real patient data", self.readme)
        self.assertIn("NO-GO", self.gates)
        self.assertIn("production EF Core migration baseline", self.gates)
        self.assertIn("tenant isolation", self.gates.lower())

    def test_production_compose_is_not_accidentally_published(self):
        # Keep this guard until migration, RLS, trusted-proxy and coordinated
        # database/object/key restore gates have passed and a deployable stack
        # receives separate review and approval.
        self.assertFalse((PRODUCTION / "compose.production.yaml").exists())

    def test_host_runbook_covers_docker_firewall_and_privilege_risks(self):
        self.assertIn("bypass UFW", self.host)
        self.assertIn("root-equivalent", self.host)
        self.assertIn("80/443", self.host)
        self.assertIn("PostgreSQL 5432", self.host)


    def test_host_preflight_is_read_only_and_checks_published_ports(self):
        self.assertIn("Read-only production host preflight", self.preflight)
        self.assertIn('"docker", "ps"', self.preflight)
        self.assertIn("parse_docker_published_ports", self.preflight)
        self.assertNotIn('"ufw", "allow"', self.preflight)
        self.assertNotIn('"docker", "compose", "up"', self.preflight)

    def test_uat_uses_synthetic_data_and_checks_tenant_isolation(self):
        self.assertIn("synthetic", self.uat.lower())
        self.assertIn("Cross-clinic", self.uat)
        self.assertIn("SHA-256", self.uat)
        self.assertIn("rollback", self.uat.lower())

    def test_privacy_template_covers_mauritanian_health_data_controls(self):
        for article in ("Article 15", "Article 16", "Articles 20–25",
                        "Articles 32–44", "Article 46", "Articles 53–56"):
            with self.subTest(article=article):
                self.assertIn(article, self.privacy)
        self.assertIn("004/2025", self.privacy)
        self.assertIn("005/2025", self.privacy)
        self.assertIn("not legal advice", self.privacy.lower())

    def test_release_runbook_requires_backup_and_safe_rollback(self):
        self.assertIn("pre-deployment gates", self.release.lower())
        self.assertIn("schema-compatible", self.release)
        self.assertIn("SHA-256", self.release)
        self.assertIn("Never restore directly over the only surviving copy", self.release)


if __name__ == "__main__":
    unittest.main()
