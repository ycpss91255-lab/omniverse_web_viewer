#!/usr/bin/env python3
"""Check Bats test collection counts against configured minimums."""

import argparse
import json
from pathlib import Path
import sys


def main():
    """Run the collection floor check and return its exit code."""
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    check = subparsers.add_parser("check", help="Check a stage's collection counts.")
    check.add_argument("--stage", required=True)
    check.add_argument("--reports", required=True, type=Path)
    check.add_argument("--floor", required=True, type=Path)
    args = parser.parse_args()

    floor = json.loads(args.floor.read_text(encoding="utf-8"))
    suites = [
        suite for suite in floor["suites"]
        if suite["stage"] == args.stage and suite["runner"] == "bats"
    ]
    if not suites:
        return 0

    report = json.loads((args.reports / "bats.json").read_text(encoding="utf-8"))
    counts = report["files"]
    exit_code = 0
    for suite in suites:
        total = sum(counts.get(path, 0) for path in suite["files"])
        minimum = suite["min"]
        if total < minimum:
            missing = [path for path in suite["files"] if path not in counts]
            detail = f"; missing: {', '.join(missing)}" if missing else ""
            print(f"{suite['id']}: {total} < {minimum}{detail}", file=sys.stderr)
            exit_code = 1
    return exit_code


if __name__ == "__main__":
    raise SystemExit(main())
