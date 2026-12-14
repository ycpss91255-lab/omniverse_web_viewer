import argparse
from pathlib import Path
import sys
import tomllib

import yaml


def validate(table_path: Path, workflow_path: Path) -> int:
    with table_path.open("rb") as table_file:
        rows = tomllib.load(table_file).get("command", [])
    with workflow_path.open(encoding="utf-8") as workflow_file:
        workflow = yaml.safe_load(workflow_file)
    jobs = workflow.get("jobs") if isinstance(workflow, dict) else None

    problems = []
    for row in rows:
        command = row.get("command", "<missing command>")
        for field in ("checkout", "command", "kind"):
            if field not in row:
                problems.append(f"{command}: {field} is required")

        if "job" in row:
            job = row["job"]
            if not isinstance(job, str) or not isinstance(jobs, dict) or job not in jobs:
                problems.append(f"{command}: job {job!r} is not a workflow job")
            for field in ("reason", "manual_step"):
                if field in row:
                    problems.append(f"{command}: {field} cannot be used with job")
        else:
            for field in ("reason", "manual_step"):
                value = row.get(field)
                if not isinstance(value, str) or not value.strip():
                    problems.append(f"{command}: {field} must be a nonblank string")

    for problem in problems:
        print(problem, file=sys.stderr)
    return int(bool(problems))


def main() -> int:
    parser = argparse.ArgumentParser()
    subcommands = parser.add_subparsers(dest="subcommand", required=True)
    validate_parser = subcommands.add_parser("validate")
    validate_parser.add_argument("table", type=Path)
    validate_parser.add_argument("--workflow", type=Path, required=True)
    args = parser.parse_args()
    return validate(args.table, args.workflow)


if __name__ == "__main__":
    sys.exit(main())
