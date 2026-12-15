#!/usr/bin/env python3
"""Check Bats and Node test collection counts against configured minimums."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


TEST_FILE_PATTERNS = ("*.bats", "*.test.js", "*.test.mjs", "*.spec.ts")
EXCLUDED_DIRS = {"node_modules", ".git", ".worker-base"}
EXCLUDED_SUBTREES = {
    (".base", "test", "bats"),
    (".base", "test", "fixtures"),
}


def count_playwright_tests(suites, reported_files, suite_id, collected):
    count = 0
    for suite in suites:
        if suite.get("file"):
            reported_files.add(suite["file"])
        for spec in suite.get("specs", []):
            if spec.get("file"):
                reported_files.add(spec["file"])
            for test in spec["tests"]:
                if (
                    test.get("projectName") == suite_id
                    and (collected or (test["status"] != "skipped" and test["results"]))
                ):
                    count += 1
        count += count_playwright_tests(
            suite.get("suites", []), reported_files, suite_id, collected
        )
    return count


def write_record(path, record):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=path.parent, delete=False
    )
    temporary_path = Path(temporary.name)
    try:
        with temporary:
            json.dump(record, temporary)
        os.replace(temporary_path, path)
    finally:
        temporary_path.unlink(missing_ok=True)


def record_error(path, digest, minimums):
    try:
        record = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        return f"suites mismatch: cannot read record: {error}"
    if not isinstance(record, dict):
        return "suites mismatch: record must be an object"
    if record.get("manifest_sha256") != digest:
        return "manifest digest mismatch"
    if record.get("stage") != path.stem:
        return f"suites mismatch: stage field is {record.get('stage')!r}"
    counts = record.get("suites")
    if not isinstance(counts, dict) or counts.keys() != minimums.keys():
        return f"suites mismatch: expected suite IDs {', '.join(sorted(minimums))}"
    for suite_id, minimum in minimums.items():
        count = counts[suite_id]
        if type(count) is not int or count < minimum:
            return f"suites mismatch: {suite_id} count {count!r} must be an integer >= {minimum}"
    return None


def verify_records(suites, digest, directories):
    stages = {}
    for suite in suites:
        stages.setdefault(suite["stage"], {})[suite["id"]] = suite["min"]
    exit_code = 0
    for stage in sorted(stages):
        candidates = (directory / f"{stage}.json" for directory in directories)
        path = next((candidate for candidate in candidates if candidate.is_file()), None)
        error = (
            record_error(path, digest, stages[stage])
            if path is not None else "missing verification record"
        )
        if error:
            print(f"{stage}: {error}", file=sys.stderr)
            exit_code = 1
    if not exit_code:
        print(f"OK stages={','.join(sorted(stages))}")
    return exit_code


def main():
    """Run the collection floor check and return its exit code."""
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    check = subparsers.add_parser("check", help="Check a stage's collection counts.")
    check.add_argument("--stage", required=True)
    check.add_argument("--reports", required=True, type=Path)
    check.add_argument("--floor", required=True, type=Path)
    check.add_argument("--record", type=Path)
    verify = subparsers.add_parser("verify-records", help="Verify all stage records.")
    verify.add_argument("--floor", required=True, type=Path)
    verify.add_argument("--records", action="append", required=True, type=Path)
    inventory = subparsers.add_parser("inventory", help="Find unassigned Bats files.")
    inventory.add_argument("--root", required=True, type=Path)
    inventory.add_argument("--floor", required=True, type=Path)
    collect_bats = subparsers.add_parser("collect-bats", help="Collect Bats test counts.")
    collect_bats.add_argument("--smoke-dir", required=True, type=Path)
    collect_bats.add_argument("--floor", required=True, type=Path)
    collect_bats.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()

    floor_bytes = args.floor.read_bytes()
    floor = json.loads(floor_bytes.decode("utf-8"))
    if args.command == "verify-records":
        return verify_records(
            floor["suites"], hashlib.sha256(floor_bytes).hexdigest(), args.records
        )
    if args.command == "collect-bats":
        declared_paths = {
            Path(path).name: path
            for suite in floor["suites"]
            if suite["runner"] == "bats"
            for path in suite["files"]
        }
        counts = {}
        for path in sorted(args.smoke_dir.glob("*.bats")):
            if not path.is_file():
                continue
            if path.name not in declared_paths:
                print(f"unassigned: {path.name}", file=sys.stderr)
                return 1
            counts[declared_paths[path.name]] = int(
                subprocess.check_output(["bats", "--count", str(path)], text=True)
            )
        args.out.write_text(json.dumps({"files": counts}), encoding="utf-8")
        return 0

    if args.command == "check":
        stage_suites = [suite for suite in floor["suites"] if suite["stage"] == args.stage]
        if not stage_suites:
            print(f"no suites for stage: {args.stage}", file=sys.stderr)
            return 1

        invalid_minimum = False
        for suite in stage_suites:
            minimum = suite["min"]
            if type(minimum) is not int or minimum < 1:
                print(f"{suite['id']}: min is not a positive integer: {suite['min']!r}", file=sys.stderr)
                invalid_minimum = True
        if invalid_minimum:
            return 1

    if args.command == "inventory":
        owners = {}
        for suite in floor["suites"]:
            for path in set(suite["files"]):
                owners.setdefault(path, []).append(suite["id"])
        discovered = {
            path.relative_to(args.root).as_posix()
            for pattern in TEST_FILE_PATTERNS
            for path in args.root.rglob(pattern)
            if path.is_file()
            and EXCLUDED_DIRS.isdisjoint(path.relative_to(args.root).parts[:-1])
            and path.relative_to(args.root).parts[:3] not in EXCLUDED_SUBTREES
        }
        unassigned = discovered - owners.keys()
        for path in sorted(unassigned):
            print(f"unassigned: {path}", file=sys.stderr)
        duplicates = sorted(path for path, suites in owners.items() if len(suites) > 1)
        for path in duplicates:
            print(f"duplicate: {path} owned by {', '.join(owners[path])}", file=sys.stderr)
        stale = sorted({
            (suite_id, path)
            for path in owners.keys() - discovered
            for suite_id in owners[path]
        })
        for suite_id, path in stale:
            print(f"stale: {suite_id}: {path}", file=sys.stderr)
        bats_paths_by_name = {}
        for path in sorted(discovered):
            if path.endswith(".bats"):
                bats_paths_by_name.setdefault(Path(path).name, []).append(path)
        collisions = sorted(
            (name, paths) for name, paths in bats_paths_by_name.items() if len(paths) > 1
        )
        for name, paths in collisions:
            print(f"basename collision: {name}: {', '.join(paths)}", file=sys.stderr)
        return int(bool(unassigned or duplicates or stale or collisions))

    exit_code = 0
    suite_counts = {}
    for runner in ("bats", "node"):
        suites = [
            suite for suite in floor["suites"]
            if suite["stage"] == args.stage and suite["runner"] == runner
        ]
        if not suites:
            continue

        report_path = args.reports / f"{runner}.json"
        if not report_path.is_file():
            for suite in suites:
                print(f"{suite['id']}: missing report: {runner}.json", file=sys.stderr)
            exit_code = 1
            continue
        counts = json.loads(report_path.read_text(encoding="utf-8"))["files"]
        for suite in suites:
            total = sum(counts.get(path, 0) for path in suite["files"])
            suite_counts[suite["id"]] = total
            minimum = suite["min"]
            missing = [path for path in suite["files"] if path not in counts]
            if total < minimum:
                detail = ""
                if runner == "bats" and missing:
                    detail = f"; missing: {', '.join(missing)}"
                print(f"{suite['id']}: {total} < {minimum}{detail}", file=sys.stderr)
                exit_code = 1
            elif runner == "bats" and missing:
                for path in missing:
                    print(f"{suite['id']}: missing: {path}", file=sys.stderr)
                exit_code = 1
            if runner == "bats":
                for path in suite["files"]:
                    if counts.get(path) == 0:
                        print(f"{suite['id']}: no collected tests: {path}", file=sys.stderr)
                        exit_code = 1
            if runner == "node":
                for path in missing:
                    print(f"{suite['id']}: missing: {path}", file=sys.stderr)
                    exit_code = 1
                for path in suite["files"]:
                    if counts.get(path) == 0:
                        print(f"{suite['id']}: no passing tests: {path}", file=sys.stderr)
                        exit_code = 1
    for suite in floor["suites"]:
        if suite["stage"] != args.stage or suite["runner"] != "playwright":
            continue
        report_name = f"playwright-{suite['id']}.json"
        report_path = args.reports / report_name
        if not report_path.is_file():
            print(f"{suite['id']}: missing report: {report_name}", file=sys.stderr)
            exit_code = 1
            continue
        report = json.loads(report_path.read_text(encoding="utf-8"))
        reported_files = set()
        count = count_playwright_tests(
            report["suites"], reported_files, suite["id"], suite.get("count") == "collected"
        )
        suite_counts[suite["id"]] = count
        minimum = suite["min"]
        if count < minimum:
            print(f"{suite['id']}: {count} < {minimum}", file=sys.stderr)
            exit_code = 1
        for path in suite["files"]:
            if not any(path == file or path.endswith(f"/{file}") for file in reported_files):
                print(f"{suite['id']}: missing: {path}", file=sys.stderr)
                exit_code = 1
    if exit_code == 0 and args.record is not None:
        write_record(args.record, {
            "manifest_sha256": hashlib.sha256(floor_bytes).hexdigest(),
            "stage": args.stage,
            "suites": suite_counts,
        })
    return exit_code


if __name__ == "__main__":
    raise SystemExit(main())
