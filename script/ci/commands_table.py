import argparse
from pathlib import Path
import subprocess
import sys
import tomllib

import yaml


def read_rows(table_path: Path) -> list[dict]:
    with table_path.open("rb") as table_file:
        return tomllib.load(table_file).get("command", [])


def validate(table_path: Path, workflow_path: Path) -> int:
    rows = read_rows(table_path)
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


def generate(table_path: Path, output_path: Path, check: bool) -> int:
    lines = [
        "# Command coverage",
        "",
        "| Checkout | Command | Kind | Evidence |",
        "|---|---|---|---|",
    ]
    rows = sorted(read_rows(table_path), key=lambda row: (row["checkout"], row["command"]))
    for row in rows:
        if "job" in row:
            evidence = f"job: `{row['job']}`"
        else:
            evidence = f"manual: {row['reason']}; step: {row['manual_step']}"
        cells = (row["checkout"], f"`{row['command']}`", row["kind"], evidence)
        lines.append("| " + " | ".join(cell.replace("|", r"\|") for cell in cells) + " |")
    document = ("\n".join(lines) + "\n").encode("utf-8")

    if not check:
        output_path.write_bytes(document)
        return 0

    try:
        if output_path.read_bytes() == document:
            return 0
    except FileNotFoundError:
        pass
    print(f"{output_path} is out of date", file=sys.stderr)
    return 1


def recipes(table_path: Path, justfile_dir: Path) -> int:
    try:
        listing = subprocess.run(
            ["just", "--list", "--list-submodules"],
            cwd=justfile_dir,
            capture_output=True,
            text=True,
        )
    except OSError as error:
        print(f"just: {error}", file=sys.stderr)
        return 2
    if listing.returncode != 0:
        print(listing.stderr.rstrip() or f"just exited with status {listing.returncode}", file=sys.stderr)
        return 2

    listed = set()
    modules = []
    for line in listing.stdout.splitlines():
        content = line.lstrip(" ")
        level = (len(line) - len(content)) // 4
        if not content.strip() or content.strip() == "Available recipes:":
            continue
        name = content.split(maxsplit=1)[0]
        del modules[level - 1:]
        if name.endswith(":"):
            modules.append(name[:-1])
        else:
            listed.add("just " + " ".join([*modules, name]))

    if not listed:
        print("just did not list any public recipes", file=sys.stderr)
        return 2

    expected = {
        row["command"]
        for row in read_rows(table_path)
        if row.get("checkout") == "owv" and row.get("kind") == "recipe"
    }
    for command in sorted(listed - expected):
        print(f"{command}: recipe is not in the command table", file=sys.stderr)
    for command in sorted(expected - listed):
        print(f"{command}: table row is not a public recipe", file=sys.stderr)
    return int(listed != expected)


def main() -> int:
    parser = argparse.ArgumentParser()
    subcommands = parser.add_subparsers(dest="subcommand", required=True)
    validate_parser = subcommands.add_parser("validate")
    validate_parser.add_argument("table", type=Path)
    validate_parser.add_argument("--workflow", type=Path, required=True)
    generate_parser = subcommands.add_parser("generate")
    generate_parser.add_argument("table", type=Path)
    generate_parser.add_argument("--output", type=Path, required=True)
    generate_parser.add_argument("--check", action="store_true")
    recipes_parser = subcommands.add_parser("recipes")
    recipes_parser.add_argument("table", type=Path)
    recipes_parser.add_argument("--justfile-dir", type=Path, required=True)
    args = parser.parse_args()
    if args.subcommand == "validate":
        return validate(args.table, args.workflow)
    if args.subcommand == "recipes":
        return recipes(args.table, args.justfile_dir)
    return generate(args.table, args.output, args.check)


if __name__ == "__main__":
    sys.exit(main())
