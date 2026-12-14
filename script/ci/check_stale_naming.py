#!/usr/bin/env python3
"""Check tracked or explicitly listed files for stale names."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys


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
            for rule_id, pattern in rules:
                if pattern.search(relpath):
                    print(f"{relpath}: [{rule_id}] path")
                    found = True
            content = (args.root / relpath).read_bytes().decode(errors="replace")
            for lineno, line in enumerate(content.splitlines(), start=1):
                for rule_id, pattern in rules:
                    if pattern.search(line):
                        print(f"{relpath}:{lineno}: [{rule_id}] {line.strip()}")
                        found = True
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"Scan error: {error}", file=sys.stderr)
        return 2

    return int(found)


if __name__ == "__main__":
    sys.exit(main())
