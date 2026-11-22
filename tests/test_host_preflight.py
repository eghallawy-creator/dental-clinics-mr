"""Synthetic unit tests for the read-only Linux/Docker host preflight."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "infra" / "production"))
from host_preflight import (  # noqa: E402
    evaluate_snapshot,
    parse_docker_published_ports,
    parse_listening_sockets,
    parse_os_release,
)


class HostPreflightParsingTests(unittest.TestCase):
    def test_parse_os_release_handles_quotes_and_comments(self):
        parsed = parse_os_release(
            '# comment\nID=ubuntu\nVERSION_ID="24.04"\nNAME=\'Ubuntu\'\n'
        )
        self.assertEqual(parsed["ID"], "ubuntu")
        self.assertEqual(parsed["VERSION_ID"], "24.04")
        self.assertEqual(parsed["NAME"], "Ubuntu")

    def test_parse_listeners_identifies_loopback_and_wildcard(self):
        parsed = parse_listening_sockets(
            "LISTEN 0 4096 127.0.0.1:5432 0.0.0.0:*\n"
            "LISTEN 0 4096 0.0.0.0:8080 0.0.0.0:*\n"
            "LISTEN 0 4096 [::]:443 [::]:*\n"
        )
        self.assertEqual([item["port"] for item in parsed], [5432, 8080, 443])
        self.assertTrue(parsed[0]["loopback"])
        self.assertFalse(parsed[0]["wildcard"])
        self.assertTrue(parsed[1]["wildcard"])
        self.assertTrue(parsed[2]["wildcard"])

    def test_parse_docker_ports_treats_missing_host_as_public(self):
        parsed = parse_docker_published_ports(
            "127.0.0.1:18080->8080/tcp, "
            "0.0.0.0:5432->5432/tcp, "
            "[::]:5432->5432/tcp, "
            "5433->5432/tcp"
        )
        self.assertEqual([item["port"] for item in parsed], [18080, 5432, 5432, 5433])
        self.assertTrue(parsed[0]["loopback"])
        self.assertTrue(parsed[1]["wildcard"])
        self.assertTrue(parsed[2]["wildcard"])
        self.assertTrue(parsed[3]["wildcard"])


class HostPreflightPolicyTests(unittest.TestCase):
    def snapshot(self):
        return {
            "os_id": "ubuntu",
            "os_version": "24.04",
            "architecture": "x86_64",
            "docker_server": "29.0.0",
            "compose_version": "2.40.0",
            "ufw_active": True,
            "ntp_synced": True,
            "listeners": [
                {"host": "127.0.0.1", "port": 5432, "loopback": True,
                 "private": True, "wildcard": False}
            ],
            "docker_published": [],
            "memory_gib": 16,
            "root_free_gib": 100,
            "root_encrypted": True,
            "fail2ban_active": True,
            "automatic_security_updates": True,
        }

    def by_name(self, checks):
        return {check.name: check for check in checks}

    def test_hardened_synthetic_snapshot_has_no_failures_or_warnings(self):
        checks = self.by_name(evaluate_snapshot(self.snapshot()))
        self.assertTrue(all(check.status == "PASS" for check in checks.values()))

    def test_public_database_port_is_a_hard_failure(self):
        snapshot = self.snapshot()
        snapshot["docker_published"] = [
            {"host": "0.0.0.0", "port": 5432, "loopback": False,
             "private": False, "wildcard": True}
        ]
        checks = self.by_name(evaluate_snapshot(snapshot))
        self.assertEqual(checks["public-listeners"].status, "FAIL")

    def test_public_ssh_is_warning_not_hidden(self):
        snapshot = self.snapshot()
        snapshot["listeners"].append(
            {"host": "0.0.0.0", "port": 22, "loopback": False,
             "private": False, "wildcard": True}
        )
        checks = self.by_name(evaluate_snapshot(snapshot))
        self.assertEqual(checks["ssh-exposure"].status, "WARN")

    def test_unsupported_os_fails_closed(self):
        snapshot = self.snapshot()
        snapshot["os_id"] = "debian"
        checks = self.by_name(evaluate_snapshot(snapshot))
        self.assertEqual(checks["linux"].status, "FAIL")

    def test_low_memory_and_disk_are_reported_as_warnings(self):
        snapshot = self.snapshot()
        snapshot["memory_gib"] = 8
        snapshot["root_free_gib"] = 40
        checks = self.by_name(evaluate_snapshot(snapshot))
        self.assertEqual(checks["memory"].status, "WARN")
        self.assertEqual(checks["root-disk"].status, "WARN")


if __name__ == "__main__":
    unittest.main()
