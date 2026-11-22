#!/usr/bin/env python3
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

validator = Path(__file__).with_name("validate_offsite_s3_host.py")

valid_hosts = [
    "backup.example.net",
    "s3.backup.internal",
    "10.20.0.8",
    "172.16.0.10",
    "192.168.1.15",
    "8.8.8.8",
]
invalid_hosts = [
    "localhost",
    "localhost.",
    "s3.localhost",
    "seaweedfs",
    "host.docker.internal",
    "host.containers.internal",
    "metadata.google.internal",
    "127.0.0.1",
    "127.255.255.254",
    "127.1",
    "0.0.0.0",
    "169.254.169.254",
    "::1",
    "::",
    "fe80::1",
    "224.0.0.1",
    "https://backup.example.net",
    "backup.example.net:443",
    "user:secret@backup.example.net",
]

for host in valid_hosts:
    result = subprocess.run([sys.executable, str(validator), host], capture_output=True, text=True)
    if result.returncode != 0:
        raise SystemExit(f"Expected valid host {host!r}: {result.stderr}")

for host in invalid_hosts:
    result = subprocess.run([sys.executable, str(validator), host], capture_output=True, text=True)
    if result.returncode == 0:
        raise SystemExit(f"Expected invalid host to be rejected: {host!r}")

print("PASS: off-site S3 endpoint host validation")
