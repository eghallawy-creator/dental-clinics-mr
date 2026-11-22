#!/usr/bin/env python3
"""Read-only GitHub Actions runner-allocation triage; prints metadata only.

Usage:
  python3 scripts/diagnose_runner_allocation.py \
    --repo eghallawy-creator/dental-clinics-mr --run-id 45041390447

For private repositories provide GITHUB_TOKEN with Actions: read.
No job logs, secrets, patient data, or environment variables are printed.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.request
from typing import Any

API = "https://api.github.com"
REPO_PATTERN = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")


def classify_job(job: dict[str, Any]) -> str:
    """Classify the observed failure phase, never guess its root cause."""
    if (job.get("status") == "completed"
            and job.get("conclusion") == "failure"
            and not job.get("runner_id")
            and not job.get("runner_name")
            and not job.get("steps")):
        return "pre-runner failure: no assigned runner or executed steps"
    if job.get("status") in {"queued", "waiting", "pending"}:
        return "pending: no failure conclusion yet"
    if job.get("conclusion") == "success":
        return "success: inspect steps for the executed test commands"
    if job.get("steps"):
        return "runner steps recorded: inspect the job logs for test failures"
    return "undetermined: inspect job annotation and billing/Actions settings"


def api_get(url: str, token: str | None) -> dict[str, Any]:
    headers = {
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "dental-clinics-mr-runner-triage/1.0",
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            return json.load(response)
    except urllib.error.HTTPError as exc:
        raise RuntimeError(
            f"GitHub API returned HTTP {exc.code}. "
            "Verify repository access and Actions: read permission."
        ) from None
    except urllib.error.URLError as exc:
        raise RuntimeError(f"GitHub API connection failed: {exc.reason}") from None


def inspect_run(repo: str, run_id: int, token: str | None) -> dict[str, Any]:
    if not REPO_PATTERN.fullmatch(repo):
        raise ValueError("--repo must be OWNER/REPO")
    if run_id <= 0:
        raise ValueError("--run-id must be a positive integer")
    jobs: list[dict[str, Any]] = []
    page = 1
    while True:
        url = f"{API}/repos/{repo}/actions/runs/{run_id}/jobs?per_page=100&page={page}"
        payload = api_get(url, token)
        batch = payload.get("jobs")
        if not isinstance(batch, list):
            raise RuntimeError("GitHub API returned no jobs array")
        jobs.extend(batch)
        if len(batch) < 100:
            break
        page += 1
    inspected = []
    for job in jobs:
        inspected.append({
            "id": job.get("id"),
            "name": job.get("name"),
            "status": job.get("status"),
            "conclusion": job.get("conclusion"),
            "runner_id": job.get("runner_id"),
            "runner_name": job.get("runner_name"),
            "step_count": len(job.get("steps") or []),
            "started_at": job.get("started_at"),
            "completed_at": job.get("completed_at"),
            "url": job.get("html_url"),
            "diagnosis": classify_job(job),
        })
    pre_runner = [job for job in inspected
                  if job["diagnosis"].startswith("pre-runner failure")]
    return {
        "repository": repo,
        "run_id": run_id,
        "run_url": f"https://github.com/{repo}/actions/runs/{run_id}",
        "jobs_found": len(inspected),
        "pre_runner_failures": len(pre_runner),
        "jobs": inspected,
        "next_step": (
            "Open a failed job in the GitHub web UI and read its annotation. "
            "Check account Billing & licensing > Usage and Budgets and alerts, "
            "then repository Settings > Actions > General. "
            "If unexplained, send the run URL and job IDs to GitHub Support. "
            "This report cannot identify billing restrictions or runner pool causes."
        ),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", required=True, help="GitHub OWNER/REPO")
    parser.add_argument("--run-id", required=True, type=int, help="GitHub Actions run ID")
    args = parser.parse_args(argv)
    try:
        report = inspect_run(args.repo, args.run_id, os.getenv("GITHUB_TOKEN"))
    except (ValueError, RuntimeError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 2
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
