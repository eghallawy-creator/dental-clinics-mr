#!/usr/bin/env python3
"""Generate local SeaweedFS/OpenBao lab credentials. SYNTHETIC DATA ONLY."""
import argparse
import os
from pathlib import Path
import re
import secrets

HERE = Path(__file__).resolve().parent
IMAGE = re.compile(r"^chrislusf/seaweedfs:(?!latest$)[A-Za-z0-9_.-]+$|^chrislusf/seaweedfs@sha256:[a-f0-9]{64}$")
OPENBAO_IMAGE = "ghcr.io/openbao/openbao:2.7.2"
RESTIC_IMAGE = "restic/restic:0.20.0"


def make_env(image: str, directory: Path = HERE) -> Path:
    if not IMAGE.fullmatch(image):
        raise ValueError("Specify a reviewed pinned chrislusf/seaweedfs image tag or sha256 digest; never latest.")
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / ".env"
    # Exclusive create prevents accidental replacement of active credentials.
    fd = os.open(str(path), os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write("SEAWEEDFS_IMAGE=" + image + "\n")
            handle.write("OPENBAO_IMAGE=" + OPENBAO_IMAGE + "\n")
            handle.write("RESTIC_IMAGE=" + RESTIC_IMAGE + "\n")
            handle.write("OPENBAO_ROOT_TOKEN=" + secrets.token_hex(32) + "\n")
            handle.write("DENTAL_S3_ACCESS_KEY=" + secrets.token_hex(12) + "\n")
            handle.write("DENTAL_S3_SECRET_KEY=" + secrets.token_urlsafe(48) + "\n")
            handle.write("DENTAL_KMS_KEY_ID=dental-medical-files\n")
        if os.name == "posix":
            os.chmod(path, 0o600)
    except BaseException:
        path.unlink(missing_ok=True)
        raise
    return path


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", required=True, help="Reviewed pinned image, e.g. chrislusf/seaweedfs:<version>")
    args = parser.parse_args()
    try:
        make_env(args.image)
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    print("Synthetic lab credentials generated with a local OpenBao root token and S3 identity. Keep .env private; never use real medical data.")
