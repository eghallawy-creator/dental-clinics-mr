#!/usr/bin/env python3
"""Fail CI if an unsupported Vercel deployment artifact is committed.

Dental Clinics MR requires self-managed production hosting. This check deliberately
only inspects committed source layout; it does not attest production readiness.
"""
from __future__ import annotations

from pathlib import Path
import sys

FORBIDDEN_FILES = frozenset({'vercel.json', 'now.json'})
FORBIDDEN_DIRS = frozenset({'.vercel'})
SKIP_DIRS = frozenset({'.git', '.dart_tool', 'node_modules', '.venv', 'venv', 'build', 'dist'})


def scan(root: Path) -> list[str]:
    """Return repo-relative forbidden deployment artifacts, in stable order."""
    hits: set[str] = set()
    for item in root.rglob('*'):
        parts = item.relative_to(root).parts
        if any(part in SKIP_DIRS for part in parts[:-1]):
            continue
        if item.is_file() and item.name in FORBIDDEN_FILES:
            hits.add(item.relative_to(root).as_posix())
        elif item.is_dir() and item.name in FORBIDDEN_DIRS:
            hits.add(item.relative_to(root).as_posix() + '/')
    return sorted(hits)


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if len(args) > 1:
        print('Usage: check_hosting_policy.py [repo-root]', file=sys.stderr)
        return 2
    root = Path(args[0] if args else '.').resolve()
    if not root.is_dir():
        print(f'Not a directory: {root}', file=sys.stderr)
        return 2
    hits = scan(root)
    if hits:
        print('FAIL: Vercel/Now deployment artifacts are prohibited by project policy:')
        for path in hits:
            print(f' - {path}')
        return 1
    print('PASS: no Vercel/Now deployment artifacts found (static policy only).')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
