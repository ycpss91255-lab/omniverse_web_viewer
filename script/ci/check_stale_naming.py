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


def load_config(config_path):
    """Load rules and allowlist entries from the config file."""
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
    return rules, exceptions_by_path


def list_files(root, file_list):
    """Yield relative paths from Git or a NUL-delimited file."""
    if file_list is None:
        names = subprocess.check_output(["git", "-C", str(root), "ls-files", "-z"])
    else:
        names = file_list.read_bytes()
    for name in filter(None, names.split(b"\0")):
        yield os.fsdecode(name)


def read_content(path):
    """Read file contents or a symlink target as text."""
    if os.path.islink(path):
        return os.fsdecode(os.readlink(path))
    return path.read_bytes().decode(errors="replace")


def is_allowed(exceptions, rule_id, line=None):
    """Check whether an allowlist entry covers the path or line match."""
    return any(
        rule_id in entry["rules"]
        and (
            "line_contains" not in entry
            if line is None
            else entry.get("line_contains", "") in line
        )
        for entry in exceptions
    )


def scan_file(root, relpath, rules, exceptions_by_path):
    """Yield reports for stale names in a file's path and contents."""
    if EXCLUDED_COMPONENTS.intersection(relpath.split("/")):
        return
    path = root / relpath
    if not os.path.lexists(path):
        return

    exceptions = exceptions_by_path.get(relpath, ())
    for rule_id, pattern in rules:
        if pattern.search(relpath) and not is_allowed(exceptions, rule_id):
            yield f"{relpath}: [{rule_id}] path"

    content = read_content(path)
    for lineno, line in enumerate(content.splitlines(), start=1):
        for rule_id, pattern in rules:
            if pattern.search(line) and not is_allowed(exceptions, rule_id, line):
                yield f"{relpath}:{lineno}: [{rule_id}] {line.strip()}"


def main():
    """Report stale names and return the check's exit status."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path("."))
    parser.add_argument("--file-list", type=Path)
    args = parser.parse_args()

    config_path = Path(__file__).resolve().parent / "stale_naming.json"
    try:
        rules, exceptions_by_path = load_config(config_path)
    except (OSError, KeyError, TypeError, ValueError, re.error) as error:
        print(f"Config error in {config_path}: {error}", file=sys.stderr)
        return 2

    found = False
    try:
        for relpath in list_files(args.root, args.file_list):
            for report in scan_file(args.root, relpath, rules, exceptions_by_path):
                print(report)
                found = True
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"Scan error: {error}", file=sys.stderr)
        return 2

    return int(found)


if __name__ == "__main__":
    sys.exit(main())
