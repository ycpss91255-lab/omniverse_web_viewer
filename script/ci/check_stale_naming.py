#!/usr/bin/env python3
"""Check tracked or explicitly listed files for stale names."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys


EXCLUDED_COMPONENTS = frozenset({".git", ".base", "node_modules"})


def main():
    """Report stale names and return the check's exit status."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path("."))
    parser.add_argument("--file-list", type=Path)
    args = parser.parse_args()

    config_path = Path(__file__).resolve().parent / "stale_naming.json"
    try:
        config = json.loads(config_path.read_text(encoding="utf-8"))
        rule_configs = config["rules"]
        if not isinstance(rule_configs, list):
            raise ValueError("rules must be a list")
        rules = []
        for rule in rule_configs:
            rule_id = rule["id"]
            if not isinstance(rule_id, str):
                raise ValueError("rule id must be a string")
            rules.append((rule_id, re.compile(rule["pattern"], re.IGNORECASE)))
        allowlist = config.get("allowlist", [])
        if not isinstance(allowlist, list):
            raise ValueError("allowlist must be a list")
        exceptions_by_path = {}
        for entry in allowlist:
            if (
                not isinstance(entry, dict)
                or not isinstance(entry.get("path"), str)
                or not isinstance(entry.get("rules"), list)
                or not all(isinstance(rule_id, str) for rule_id in entry["rules"])
                or not isinstance(entry.get("line_contains", ""), str)
            ):
                raise ValueError("invalid allowlist entry")
            exceptions_by_path.setdefault(entry["path"], []).append(entry)
    except (OSError, KeyError, TypeError, ValueError, re.error) as error:
        print(f"Config error in {config_path}: {error}", file=sys.stderr)
        return 2

    found = False
    try:
        if args.file_list is None:
            file_list = subprocess.check_output(
                ["git", "-C", str(args.root), "ls-files", "-z"]
            )
        else:
            file_list = args.file_list.read_bytes()

        for name in filter(None, file_list.split(b"\0")):
            relpath = os.fsdecode(name)
            if EXCLUDED_COMPONENTS.intersection(relpath.split("/")):
                continue
            if not os.path.lexists(args.root / relpath):
                continue
            exceptions = exceptions_by_path.get(relpath, ())
            for rule_id, pattern in rules:
                if pattern.search(relpath) and not any(
                    rule_id in entry["rules"] and "line_contains" not in entry
                    for entry in exceptions
                ):
                    print(f"{relpath}: [{rule_id}] path")
                    found = True
            content = (
                os.fsdecode(os.readlink(args.root / relpath))
                if os.path.islink(args.root / relpath)
                else (args.root / relpath).read_bytes().decode(errors="replace")
            )
            for lineno, line in enumerate(content.splitlines(), start=1):
                for rule_id, pattern in rules:
                    if pattern.search(line) and not any(
                        rule_id in entry["rules"] and entry.get("line_contains", "") in line
                        for entry in exceptions
                    ):
                        print(f"{relpath}:{lineno}: [{rule_id}] {line.strip()}")
                        found = True
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"Scan error: {error}", file=sys.stderr)
        return 2

    return int(found)


if __name__ == "__main__":
    sys.exit(main())
