#!/usr/bin/env python3
"""Read-only production host preflight for Dental Clinics MR.

Checks host prerequisites only. It does not install packages, change firewall
rules, start containers, inspect application data, or approve clinical production.
"""
from __future__ import annotations

import argparse
import ipaddress
import json
import os
import platform
import re
import shutil
import subprocess
import sys
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any


@dataclass(frozen=True)
class Check:
    name: str
    status: str
    detail: str


def parse_os_release(content: str) -> dict[str, str]:
    values: dict[str, str] = {}
    for raw_line in content.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key] = value.strip().strip('"').strip("'")
    return values


def parse_listening_sockets(content: str) -> list[dict[str, Any]]:
    sockets: list[dict[str, Any]] = []
    for raw_line in content.splitlines():
        fields = raw_line.split()
        if len(fields) < 4:
            continue
        local = fields[3]
        if local.startswith("[") and "]:" in local:
            host, port_text = local[1:].rsplit("]:", 1)
        else:
            host, separator, port_text = local.rpartition(":")
            if not separator:
                continue
        if not port_text.isdigit():
            continue
        wildcard = host in {"*", "0.0.0.0", "::"}
        try:
            address = ipaddress.ip_address(host.strip("[]"))
            loopback = address.is_loopback
            private = address.is_private or address.is_link_local or loopback
        except ValueError:
            loopback = host.lower() == "localhost"
            private = loopback
        sockets.append({
            "host": host.strip("[]"),
            "port": int(port_text),
            "loopback": loopback,
            "private": private,
            "wildcard": wildcard,
        })
    return sockets


def parse_docker_published_ports(content: str) -> list[dict[str, Any]]:
    """Parse Docker's Ports column; an omitted host IP means wildcard exposure."""
    published: list[dict[str, Any]] = []
    pattern = re.compile(r"(?:(\[[^\]]+\]|[0-9a-fA-F:.]+):)?(\d+)->")
    for match in pattern.finditer(content):
        raw_host, port_text = match.groups()
        host = raw_host.strip("[]") if raw_host else "*"
        wildcard = host in {"*", "0.0.0.0", "::"}
        try:
            address = ipaddress.ip_address(host)
            loopback = address.is_loopback
            private = address.is_private or address.is_link_local or loopback
        except ValueError:
            loopback = host.lower() == "localhost"
            private = loopback
        published.append({
            "host": host,
            "port": int(port_text),
            "loopback": loopback,
            "private": private,
            "wildcard": wildcard,
        })
    return published


def evaluate_snapshot(snapshot: dict[str, Any]) -> list[Check]:
    checks: list[Check] = []
    os_id = str(snapshot.get("os_id", "")).lower()
    os_version = str(snapshot.get("os_version", ""))
    if os_id == "ubuntu" and os_version in {"22.04", "24.04"}:
        checks.append(Check("linux", "PASS", f"Ubuntu {os_version} LTS"))
    else:
        checks.append(Check("linux", "FAIL", f"Unsupported host OS: {os_id or 'unknown'} {os_version}"))

    arch = str(snapshot.get("architecture", ""))
    checks.append(Check(
        "architecture",
        "PASS" if arch in {"x86_64", "aarch64"} else "FAIL",
        arch or "Unsupported/unknown architecture",
    ))
    checks.append(Check(
        "docker-engine",
        "PASS" if snapshot.get("docker_server") else "FAIL",
        f"Docker Engine {snapshot['docker_server']} is reachable"
        if snapshot.get("docker_server") else "Docker daemon is unavailable to this user",
    ))
    checks.append(Check(
        "docker-compose",
        "PASS" if snapshot.get("compose_version") else "FAIL",
        f"Docker Compose {snapshot['compose_version']} is available"
        if snapshot.get("compose_version") else "Docker Compose v2 plugin is unavailable",
    ))
    checks.append(Check(
        "firewall",
        "PASS" if snapshot.get("ufw_active") else "FAIL",
        "UFW reports Status: active" if snapshot.get("ufw_active")
        else "UFW is not active; configure and verify inbound policy before deployment",
    ))
    checks.append(Check(
        "time-sync",
        "PASS" if snapshot.get("ntp_synced") else "FAIL",
        "system clock reports NTP synchronized" if snapshot.get("ntp_synced")
        else "NTP is not synchronized; correct clock drift before TLS, audit and backup operations",
    ))

    listeners = snapshot.get("listeners", []) + snapshot.get("docker_published", [])
    exposed = [s for s in listeners if s.get("wildcard") or not s.get("private", False)]
    blocked = [s for s in exposed if s.get("port") not in {22, 80, 443}]
    if blocked:
        detail = ", ".join(f"{s['host']}:{s['port']}" for s in blocked)
        checks.append(Check("public-listeners", "FAIL", f"Unexpected non-private listening ports: {detail}"))
    else:
        checks.append(Check("public-listeners", "PASS", "No unexpected wildcard/public listeners detected"))

    ssh_public = any(
        s.get("port") == 22 and (s.get("wildcard") or not s.get("private", False))
        for s in listeners
    )
    checks.append(Check(
        "ssh-exposure",
        "WARN" if ssh_public else "PASS",
        "SSH listens beyond loopback; restrict source IPs or require VPN/bastion access"
        if ssh_public else "No wildcard/public SSH listener detected",
    ))

    memory = float(snapshot.get("memory_gib", 0))
    checks.append(Check(
        "memory", "PASS" if memory >= 16 else "WARN",
        f"{memory:.1f} GiB RAM; pilot sizing target is at least 16 GiB",
    ))
    disk = float(snapshot.get("root_free_gib", 0))
    checks.append(Check(
        "root-disk", "PASS" if disk >= 100 else "WARN",
        f"{disk:.1f} GiB free; pilot sizing target is at least 100 GiB free",
    ))
    encrypted = snapshot.get("root_encrypted") is True
    checks.append(Check(
        "root-encryption", "PASS" if encrypted else "WARN",
        "dm-crypt ancestry detected" if encrypted
        else "Encryption is not proven; obtain provider evidence or verify LUKS/dm-crypt and backup encryption manually",
    ))
    fail2ban = bool(snapshot.get("fail2ban_active"))
    checks.append(Check(
        "fail2ban", "PASS" if fail2ban else "WARN",
        "fail2ban service is active" if fail2ban
        else "fail2ban is not active; document an equivalent SSH intrusion-control measure",
    ))
    updates = bool(snapshot.get("automatic_security_updates"))
    checks.append(Check(
        "security-updates", "PASS" if updates else "WARN",
        "automatic security updates are active" if updates
        else "Automatic security updates were not detected; define a tested patch/reboot window",
    ))
    return checks


def _run(command: list[str], timeout: int = 8) -> str:
    try:
        completed = subprocess.run(
            command, capture_output=True, text=True, timeout=timeout, check=False
        )
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return completed.stdout.strip() if completed.returncode == 0 else ""


def collect_snapshot() -> dict[str, Any]:
    os_path = Path("/etc/os-release")
    os_text = os_path.read_text(encoding="utf-8") if os_path.exists() else ""
    release = parse_os_release(os_text)
    docker_server = _run(["docker", "info", "--format", "{{.ServerVersion}}"])
    compose_version = _run(["docker", "compose", "version", "--short"])
    ufw_text = _run(["ufw", "status"])
    ntp_text = _run(["timedatectl", "show", "-p", "NTPSynchronized", "--value"])
    ss_text = _run(["ss", "-H", "-lnt"])
    docker_ports = _run(["docker", "ps", "--format", "{{.Ports}}"])
    root_source = _run(["findmnt", "-n", "-o", "SOURCE", "/"])
    ancestry = _run(["lsblk", "-s", "-n", "-o", "TYPE", root_source]) if root_source else ""
    memory_bytes = os.sysconf("SC_PAGE_SIZE") * os.sysconf("SC_PHYS_PAGES")
    root_free_bytes = shutil.disk_usage("/").free
    fail2ban = _run(["systemctl", "is-active", "fail2ban"]) == "active"
    updates = any(
        _run(["systemctl", "is-active", unit]) == "active"
        for unit in ("unattended-upgrades", "apt-daily-upgrade.timer")
    )
    return {
        "os_id": release.get("ID", ""),
        "os_version": release.get("VERSION_ID", ""),
        "architecture": platform.machine(),
        "docker_server": docker_server,
        "compose_version": compose_version,
        "ufw_active": "status: active" in ufw_text.lower(),
        "ntp_synced": ntp_text.lower() == "yes",
        "listeners": parse_listening_sockets(ss_text),
        "docker_published": parse_docker_published_ports(docker_ports),
        "memory_gib": memory_bytes / (1024 ** 3),
        "root_free_gib": root_free_bytes / (1024 ** 3),
        "root_encrypted": "crypt" in ancestry.lower().split(),
        "fail2ban_active": fail2ban,
        "automatic_security_updates": updates,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true", help="emit machine-readable JSON")
    args = parser.parse_args(argv)
    checks = evaluate_snapshot(collect_snapshot())
    failures = sum(check.status == "FAIL" for check in checks)
    warnings = sum(check.status == "WARN" for check in checks)
    summary = "BLOCKED" if failures else (
        "HOST_BASELINE_OK_WITH_WARNINGS" if warnings else "HOST_BASELINE_OK"
    )
    report = {"summary": summary, "checks": [asdict(check) for check in checks]}
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        print("Dental Clinics MR — read-only production host preflight")
        print("This is not an application, privacy, backup or clinical go-live approval.\n")
        for check in checks:
            print(f"[{check.status:4}] {check.name}: {check.detail}")
        print(f"\nResult: {summary} ({failures} fail, {warnings} warning)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
