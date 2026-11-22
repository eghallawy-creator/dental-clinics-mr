#!/usr/bin/env python3
"""Issue a 5-minute HS256 token for disposable FAKE PowerSync lab identities ONLY.

Never ship this signer or the PS_LAB_JWT_SECRET to Flutter clients or production.
"""
import argparse
import base64
import hashlib
import hmac
import json
import os
import time


FAKE_SUBJECTS = frozenset(("fake-clinic-a", "fake-clinic-b"))


def _b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def issue_fake_lab_token(subject: str, secret: str, *, now: int | None = None) -> str:
    if subject not in FAKE_SUBJECTS:
        raise ValueError("Only the two fixed FAKE lab subjects are permitted")
    if not secret or len(secret.encode("utf-8")) < 32 or "REPLACE" in secret:
        raise ValueError("Generate a unique random, 32+ character lab-only secret")
    issued = int(time.time() if now is None else now)
    header = {"alg": "HS256", "typ": "JWT"}
    payload = {
        "iss": "powersync-synthetic-lab",
        "aud": "authenticated",
        "sub": subject,
        "role": "authenticated",
        "iat": issued,
        "exp": issued + 300,
    }
    parts = [
        _b64(json.dumps(header, separators=(",", ":")).encode("utf-8")),
        _b64(json.dumps(payload, separators=(",", ":")).encode("utf-8")),
    ]
    signed = ".".join(parts)
    signature = hmac.new(secret.encode("utf-8"), signed.encode("ascii"), hashlib.sha256).digest()
    return signed + "." + _b64(signature)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("subject", choices=sorted(FAKE_SUBJECTS))
    args = parser.parse_args()
    secret = os.environ.get("PS_LAB_JWT_SECRET", "")
    print(issue_fake_lab_token(args.subject, secret))


if __name__ == "__main__":
    main()
