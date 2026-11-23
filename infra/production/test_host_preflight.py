import unittest

from host_preflight import (\n    evaluate_snapshot, parse_docker_published_ports, parse_listening_sockets, parse_os_release,\n)


class HostPreflightTests(unittest.TestCase):
    def test_parse_os_release(self):
        parsed = parse_os_release('ID=ubuntu\nVERSION_ID="24.04"\nNAME="Ubuntu"\n')
        self.assertEqual(parsed["ID"], "ubuntu")
        self.assertEqual(parsed["VERSION_ID"], "24.04")

    def test_parse_loopback_and_wildcard_sockets(self):
        sockets = parse_listening_sockets(
            "LISTEN 0 4096 127.0.0.1:5432 0.0.0.0:*\n"
            "LISTEN 0 4096 [::]:9090 [::]:*\n"
            "LISTEN 0 4096 10.0.0.4:8080 0.0.0.0:*\n"
        )
        self.assertEqual(len(sockets), 3)
        self.assertTrue(sockets[0]["loopback"])
        self.assertFalse(sockets[0]["wildcard"])
        self.assertTrue(sockets[1]["wildcard"])
        self.assertTrue(sockets[2]["private"])

    def healthy_snapshot(self):
        return {
            "os_id": "ubuntu",
            "os_version": "24.04",
            "architecture": "x86_64",
            "docker_server": "28.0.0",
            "compose_version": "2.32.0",
            "ufw_active": True,
            "ntp_synced": True,
            "listeners": parse_listening_sockets(
                "LISTEN 0 4096 127.0.0.1:5432 0.0.0.0:*\n"
                "LISTEN 0 4096 0.0.0.0:443 0.0.0.0:*\n"
            ),
            "docker_published": [],
            "memory_gib": 16,
            "root_free_gib": 120,
            "root_encrypted": True,
            "fail2ban_active": True,
            "automatic_security_updates": True,
        }

    def test_healthy_host_has_no_failures(self):
        checks = evaluate_snapshot(self.healthy_snapshot())
        self.assertFalse([check for check in checks if check.status == "FAIL"])

    def test_public_postgres_listener_blocks_host(self):
        snapshot = self.healthy_snapshot()
        snapshot["listeners"] = parse_listening_sockets(
            "LISTEN 0 4096 0.0.0.0:5432 0.0.0.0:*\n"
        )
        checks = evaluate_snapshot(snapshot)
        self.assertTrue(any(
            check.name == "public-listeners" and check.status == "FAIL"
            for check in checks
        ))

    def test_private_service_binding_is_not_misclassified_as_public(self):
        snapshot = self.healthy_snapshot()
        snapshot["listeners"] = parse_listening_sockets(
            "LISTEN 0 4096 10.0.0.4:5432 0.0.0.0:*\n"
        )
        checks = evaluate_snapshot(snapshot)
        self.assertFalse(any(
            check.name == "public-listeners" and check.status == "FAIL"
            for check in checks
        ))

    def test_docker_published_postgres_port_blocks_host(self):
        snapshot = self.healthy_snapshot()
        snapshot["docker_published"] = parse_docker_published_ports(
            "0.0.0.0:5432->5432/tcp, :::5432->5432/tcp"
        )
        checks = evaluate_snapshot(snapshot)
        self.assertTrue(any(
            check.name == "public-listeners" and check.status == "FAIL"
            for check in checks
        ))

    def test_docker_loopback_published_port_is_not_public(self):
        snapshot = self.healthy_snapshot()
        snapshot["docker_published"] = parse_docker_published_ports(
            "127.0.0.1:5432->5432/tcp"
        )
        checks = evaluate_snapshot(snapshot)
        self.assertFalse(any(
            check.name == "public-listeners" and check.status == "FAIL"
            for check in checks
        ))

    def test_missing_firewall_and_ntp_block_host(self):
        snapshot = self.healthy_snapshot()
        snapshot["ufw_active"] = False
        snapshot["ntp_synced"] = False
        checks = evaluate_snapshot(snapshot)
        failed = {check.name for check in checks if check.status == "FAIL"}
        self.assertIn("firewall", failed)
        self.assertIn("time-sync", failed)

    def test_unknown_os_blocks_host(self):
        snapshot = self.healthy_snapshot()
        snapshot["os_id"] = "unknown"
        checks = evaluate_snapshot(snapshot)
        self.assertTrue(any(
            check.name == "linux" and check.status == "FAIL"
            for check in checks
        ))

    def test_unverified_disk_encryption_is_a_warning_not_a_pass(self):
        snapshot = self.healthy_snapshot()
        snapshot["root_encrypted"] = False
        checks = evaluate_snapshot(snapshot)
        self.assertTrue(any(
            check.name == "root-encryption" and check.status == "WARN"
            for check in checks
        ))


if __name__ == "__main__":
    unittest.main()
