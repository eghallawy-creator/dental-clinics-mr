#!/usr/bin/env python3
"""Fail CI when VSTest produced no results, did not run tests, or skipped tests."""
import sys
from pathlib import Path
import xml.etree.ElementTree as ET


def verify(path: Path) -> int:
    root = ET.parse(path).getroot()
    summary = root.find("{*}ResultSummary")
    counters = root.find("{*}ResultSummary/{*}Counters")
    if summary is None or counters is None:
        raise ValueError(f"{path}: missing VSTest summary/counters")
    total = int(counters.attrib["total"])
    executed = int(counters.attrib["executed"])
    passed = int(counters.attrib["passed"])
    results = root.findall("{*}Results/{*}UnitTestResult")
    if total < 1 or executed != total or passed != total:
        raise ValueError(f"{path}: require all tests to pass; total={total}, executed={executed}, passed={passed}")
    if len(results) != total or any(result.get("outcome") != "Passed" for result in results):
        raise ValueError(f"{path}: test result records do not match passing counters")
    if summary.get("outcome") not in ("Completed", "Passed"):
        raise ValueError(f"{path}: test run did not complete successfully")
    print(f"Verified {total} executed, passing tests in {path}")
    return total


def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: check_test_results.py results.trx [more-results.trx ...]", file=sys.stderr)
        return 1
    try:
        for name in sys.argv[1:]:
            verify(Path(name))
    except (OSError, ValueError, KeyError, ET.ParseError) as error:
        print(f"Test evidence rejected: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
