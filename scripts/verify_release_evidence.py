#!/usr/bin/env python3
"""Read-only integrity checks for a human-reviewed release evidence bundle.

This NEVER deploys software, reads secret values, or authorizes patient data.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import sys

REQUIRED_GATES = (
    "ci-tests", "migration-empty-and-upgrade", "database-tenant-isolation",
    "proxy-https-and-renewal", "secrets-and-key-rotation", "postgres-pitr-restore",
    "medical-object-and-kms-restore", "sync-and-offline-conflicts",
    "monitoring-and-alerts", "log-privacy", "performance-and-capacity",
    "failure-injection", "upgrade-and-rollback", "security-review",
    "legal-and-apd-review", "pilot-uat-and-clinical-signoff",
)
SHA_RE = re.compile(r"^[a-fA-F0-9]{64}$")
COMMIT_RE = re.compile(r"^[a-fA-F0-9]{40}$")


def verify(manifest_path: Path, artifact_root: Path, now=None):
    """Return errors. Do not inspect file contents beyond a streaming SHA-256."""
    errors = []
    now = now or datetime.now(timezone.utc)
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, ValueError) as exc:
        return [f"Cannot read valid manifest: {type(exc).__name__}"]
    if not isinstance(manifest, dict):
        return ["Manifest must be a JSON object"]
    if manifest.get("environment") not in ("synthetic-pilot", "production"):
        errors.append("environment must be synthetic-pilot or production")
    if manifest.get("patient_data_enabled") is not False:
        errors.append("patient_data_enabled must be false: tool cannot authorize medical data")
    release_sha = manifest.get("release_sha")
    if not isinstance(release_sha, str) or not COMMIT_RE.fullmatch(release_sha) or set(release_sha.lower()) == {"0"}:
        errors.append("release_sha must be a real 40-hex Git commit ID")
    gates = manifest.get("gates")
    if not isinstance(gates, dict):
        return errors + ["gates must be a JSON object"]
    root = artifact_root.resolve()
    for name in REQUIRED_GATES:
        g = gates.get(name)
        if not isinstance(g, dict):
            errors.append(f"{name}: missing evidence record")
            continue
        if g.get("status") != "passed":
            errors.append(f"{name}: not passed")
        if not isinstance(g.get("reviewer"), str) or len(g["reviewer"].strip()) < 3 or "PLACEHOLDER" in g["reviewer"].upper():
            errors.append(f"{name}: named reviewer required")
        try:
            stamp = datetime.fromisoformat(g["reviewed_at"].replace("Z", "+00:00"))
            if stamp.tzinfo is None or stamp > now:
                raise ValueError("review must include past timezone-aware timestamp")
        except (KeyError, TypeError, ValueError, AttributeError):
            errors.append(f"{name}: invalid reviewed_at")
        relative = g.get("evidence_file")
        checksum = g.get("sha256")
        if not isinstance(checksum, str) or not SHA_RE.fullmatch(checksum):
            errors.append(f"{name}: missing valid SHA-256")
            continue
        if not isinstance(relative, str) or not relative or Path(relative).is_absolute() or ".." in Path(relative).parts:
            errors.append(f"{name}: evidence_file must be inside artifact root")
            continue
        path = artifact_root / relative
        try:
            # Reject symlinks at every component, including the final file.
            current = artifact_root
            for part in Path(relative).parts:
                current = current / part
                if current.is_symlink():
                    raise ValueError("symlink")
            if not path.resolve().is_relative_to(root):
                raise ValueError("outside root")
            if not path.is_file() or not (0 < path.stat().st_size <= 10 * 1024 * 1024):
                raise ValueError("missing, empty or >10 MiB")
            digest = hashlib.sha256()
            with path.open("rb") as stream:
                for block in iter(lambda: stream.read(65536), b""):
                    digest.update(block)
            if digest.hexdigest().lower() != checksum.lower():
                raise ValueError("checksum mismatch")
        except (OSError, ValueError) as exc:
            errors.append(f"{name}: invalid evidence ({exc})")
    return errors


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--artifact-root", type=Path, help="defaults to manifest parent")
    args = parser.parse_args(argv)
    errors = verify(args.manifest, args.artifact_root or args.manifest.parent)
    if errors:
        for error in errors:
            print("BLOCKED:", error, file=sys.stderr)
        print(f"BLOCKED: {len(errors)} evidence issue(s); no deployment attempted", file=sys.stderr)
        return 1
    print("Evidence manifest is structurally valid; HUMAN security, clinical and legal approval still required.")
    print("This tool does NOT authorize production, deployment, or real patient data.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
