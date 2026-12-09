#!/usr/bin/env python3
"""Check declared required status contexts against a GitHub Actions workflow."""

import argparse
import json
import sys

from check_release_gates import load_workflow


def load_checks(path):
    """Read the ruleset declaration and validate its records."""
    with open(path, encoding="utf-8") as handle:
        declaration = json.load(handle)
    checks = declaration.get("required_checks") if isinstance(declaration, dict) else None
    if not isinstance(checks, list) or not checks:
        raise ValueError(f"{path} must contain a nonempty required_checks list")
    for index, check in enumerate(checks):
        if not isinstance(check, dict) or any(
            not isinstance(check.get(field), str) or not check[field].strip()
            for field in ("name", "context", "kind")
        ) or any(
            type(check.get(field)) is not int
            for field in ("ruleset_id", "integration_id")
        ):
            raise ValueError(f"{path} has an invalid required_checks[{index}] record")
        if check["kind"] == "reusable_workflow_call":
            parts = check["context"].split(" / ")
            if len(parts) != 2 or not all(part.strip() for part in parts):
                raise ValueError(f"invalid reusable workflow context {check['context']!r}")
        elif check["kind"] != "job":
            raise ValueError(f"unknown required check kind {check['kind']!r}")
    return checks


def check_job(context, jobs):
    """Return a diagnostic if a required job context lacks a unique pin."""
    ordinary_jobs = {key: job for key, job in jobs.items() if "uses" not in job}
    producers = [
        key for key, job in ordinary_jobs.items() if job.get("name", key) == context
    ]
    if len(producers) > 1:
        return (
            f"[duplicate-context] expected one producer of {context!r}, "
            f"observed jobs {', '.join(producers)}"
        )
    if not producers and context not in ordinary_jobs:
        return f"[missing-context] no ordinary job produces expected context {context!r}"

    key = producers[0] if producers else context
    job = ordinary_jobs[key]
    if "name" not in job:
        return f"[explicit-name-missing] job {key!r}: explicit name missing for {context!r}"
    name = job["name"]
    if not isinstance(name, str) or "${{" in name:
        return (
            f"[nonliteral-name] job {key!r}: expected literal name {context!r}, "
            f"observed {name!r}"
        )
    if name != context:
        return (
            f"[name-mismatch] job {key!r}: expected name {context!r}, observed {name!r}"
        )
    return None


def check_workflow_call(context, jobs):
    """Check the caller key and report the limit of offline verification."""
    key, inner = context.split(" / ")
    print(f"Required context {context!r}: inner check {inner!r} is not verifiable offline.")
    if "uses" not in jobs.get(key, {}):
        return f"[missing-workflow-call] expected job {key!r} with uses for {context!r}"
    return None


def main():
    """Return 0 for success, 1 for violations, or 2 for invalid input."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("declaration")
    parser.add_argument("workflow")
    args = parser.parse_args()

    try:
        checks = load_checks(args.declaration)
        jobs = load_workflow(args.workflow).get("jobs")
        if not isinstance(jobs, dict):
            raise ValueError(f"{args.workflow} must contain a jobs mapping")
        for key, job in jobs.items():
            if not isinstance(key, str) or not isinstance(job, dict):
                raise ValueError(f"{args.workflow} has an invalid job entry for {key!r}")
    except (OSError, TypeError, ValueError) as exc:
        parser.error(str(exc))

    status = 0
    for check in checks:
        if check["kind"] == "job":
            violation = check_job(check["context"], jobs)
        else:
            violation = check_workflow_call(check["context"], jobs)
        if violation:
            print(violation, file=sys.stderr)
            status = 1
    if status == 0:
        print(f"{args.workflow}: required check declarations hold")
    return status


if __name__ == "__main__":
    sys.exit(main())
