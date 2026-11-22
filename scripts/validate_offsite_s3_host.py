#!/usr/bin/env python3
"""Validate a host-only off-site S3 endpoint; DNS resolution is intentionally not performed."""
from __future__ import annotations

import ipaddress
import re
import sys


def validate_host(host: str) -> None:
    if not host or host != host.strip() or any(ch.isspace() for ch in host):
        raise ValueError("S3 endpoint host must be a non-empty hostname or IP literal.")

    normalized = host.rstrip(".").lower()
    if normalized in {
        "localhost",
        "localhost.localdomain",
        "seaweedfs",
        "host.docker.internal",
        "host.containers.internal",
        "metadata.google.internal",
    } or normalized.endswith(".localhost"):
        raise ValueError("Off-site S3 endpoint cannot use a local/lab/metadata hostname.")

    try:
        address = ipaddress.ip_address(normalized)
    except ValueError:
        if re.fullmatch(r"[0-9.]+", normalized):
            raise ValueError("Numeric-looking S3 host is not a valid IP literal.")
        labels = normalized.split(".")
        if len(normalized) > 253 or any(
            not label
            or len(label) > 63
            or not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]*[a-z0-9])?", label)
            for label in labels
        ):
            raise ValueError("S3 endpoint must be a valid hostname without a scheme, path, port or credentials.")
        return

    if address.is_loopback or address.is_unspecified or address.is_link_local or address.is_multicast:
        raise ValueError("Off-site S3 endpoint cannot use loopback, unspecified, link-local or multicast IPs.")


def main() -> int:
    if len(sys.argv) != 2:
        print("Usage: validate_offsite_s3_host.py HOST", file=sys.stderr)
        return 2
    try:
        validate_host(sys.argv[1])
    except ValueError as error:
        print(str(error), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
