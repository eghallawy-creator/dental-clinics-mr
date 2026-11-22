#!/usr/bin/env python3
"""Fail the RLS CI gate on leaks, missing protected tables, or new Z3 blind spots.

Platform-admin-only rows intentionally do not expose a ClinicId equality axis to
pgrls. Their signed-admin access is independently exercised by smoke_api.py and
smoke_rls.py. The allowlist is explicit and mode-specific; a new unverified
tenant table must fail this gate until it is reviewed and classified.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
REPORTS = ROOT / "artifacts" / "pgrls"

EXPECTED_RLS_TABLES = {
    "clinics",
    "platformadmins",
    "platformauditevents",
    "subscriptionplans",
    "clinicsubscriptions",
    "staff",
    "patients",
    "visits",
    "dentalchairs",
    "appointments",
    "invoices",
    "payments",
    "audit",
    "medicalalerts",
    "toothfindings",
    "treatmentplanitems",
    "labcases",
    "syntheticpatientimages",
    "trusteddevices",
    "syncoperationreceipts",
}

PLATFORM_ADMIN_ONLY = {
    "clinics",
    "platformadmins",
    "platformauditevents",
    "subscriptionplans",
    "clinicsubscriptions",
}

ALLOWED_UNVERIFIED = {
    "anon": PLATFORM_ADMIN_ONLY,
    "cross-tenant": PLATFORM_ADMIN_ONLY,
    # Staff's first-owner provisioning path and Clinics' platform-admin write
    # path are signed, SECURITY DEFINER exceptions; direct negative/positive
    # cases are exercised by the HTTP and PostgreSQL smoke suites.
    "write": PLATFORM_ADMIN_ONLY | {"staff"},
}

REPORT_FILES = {
    "anon": "anonymous-read.json",
    "cross-tenant": "cross-tenant.json",
    "write": "write-isolation.json",
}


def normalize_table(value: str) -> str:
    return value.rsplit(".", 1)[-1].replace('"', "").strip().lower()


def fail(message: str) -> None:
    raise SystemExit(f"FAIL: {message}")


def load_report(mode: str, filename: str) -> dict[str, Any]:
    path = REPORTS / filename
    if not path.is_file():
        fail(f"missing pgrls {mode} report: {path}")
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        fail(f"cannot parse {path}: {exc}")
    if payload.get("mode") != mode:
        fail(f"{path}: expected mode {mode!r}, got {payload.get('mode')!r}")
    if not isinstance(payload.get("tables"), list):
        fail(f"{path}: missing tables array")
    return payload


def check_mode(mode: str, filename: str) -> None:
    payload = load_report(mode, filename)
    entries: dict[str, dict[str, Any]] = {}
    for item in payload["tables"]:
        if not isinstance(item, dict) or not isinstance(item.get("table"), str):
            fail(f"{filename}: malformed table entry: {item!r}")
        name = normalize_table(item["table"])
        if name in entries:
            fail(f"{filename}: duplicate table verdict for {item['table']}")
        verdict = item.get("verdict")
        if verdict not in {"isolated", "leak", "unverified"}:
            fail(f"{filename}: unknown verdict {verdict!r} for {item['table']}")
        entries[name] = item

        for policy in item.get("policies", []):
            if isinstance(policy, dict) and policy.get("verdict") == "leak":
                fail(
                    f"{mode}: policy leak in {item['table']}: "
                    f"{policy.get('policy', '<unknown>')}"
                )

    actual = set(entries)
    missing = EXPECTED_RLS_TABLES - actual
    unexpected = actual - EXPECTED_RLS_TABLES
    if missing or unexpected:
        fail(
            f"{mode}: protected-table inventory drift; "
            f"missing={sorted(missing)}, unexpected={sorted(unexpected)}"
        )

    leaks = sorted(name for name, item in entries.items() if item["verdict"] == "leak")
    if leaks:
        fail(f"{mode}: Z3/probe found cross-scope leaks in {leaks}")

    unverified = {
        name for name, item in entries.items() if item["verdict"] == "unverified"
    }
    allowed = ALLOWED_UNVERIFIED.get(mode, set())
    unexpected_unverified = sorted(unverified - allowed)
    if unexpected_unverified:
        details = {
            name: entries[name].get("note")
            or next(
                (
                    p.get("reason")
                    for p in entries[name].get("policies", [])
                    if p.get("verdict") == "unverified" and p.get("reason")
                ),
                "no reason supplied",
            )
            for name in unexpected_unverified
        }
        fail(f"{mode}: unreviewed UNVERIFIED tenant tables: {details}")

    summary = payload.get("summary", {})
    computed = {
        "tables": len(entries),
        "isolated": sum(item["verdict"] == "isolated" for item in entries.values()),
        "leak": len(leaks),
        "unverified": len(unverified),
    }
    if summary != computed:
        fail(f"{mode}: summary mismatch; reported={summary}, computed={computed}")

    print(
        f"PASS {mode}: {computed['tables']} protected tables; "
        f"{computed['isolated']} Z3-isolated; "
        f"{computed['unverified']} explicitly reviewed UNVERIFIED; "
        "0 leaks"
    )


def main() -> None:
    for mode, filename in REPORT_FILES.items():
        check_mode(mode, filename)

    for mode, filename in (
        ("escalation", "role-escalation.json"),
        ("reachability", "view-reachability.json"),
    ):
        payload = load_report(mode, filename)
        summary = payload.get("summary", {})
        if summary.get("leak") != 0 or summary.get("unverified") != 0:
            fail(
                f"{mode}: expected strict zero-leak/zero-unverified result, "
                f"got {summary}"
            )
        print(
            f"PASS {mode}: {summary.get('tables', 0)} tables; "
            "0 leaks; 0 UNVERIFIED"
        )


if __name__ == "__main__":
    main()
