import argparse
from collections.abc import Iterator
from pathlib import Path
import re
import shlex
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

        for field in ("job", "interim_job"):
            if field not in row:
                continue
            job = row[field]
            if not isinstance(job, str) or not isinstance(jobs, dict) or job not in jobs:
                problems.append(f"{command}: {field} {job!r} is not a workflow job")

        if "job" in row:
            for field in ("reason", "manual_step", "interim_job"):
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
            if "interim_job" in row:
                evidence += f"; interim job: `{row['interim_job']}`"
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


def readme_snippets(markdown: str) -> Iterator[tuple[int, str]]:
    shell_parts = re.compile(r"""((?<!\S)#.*)|'[^']*'|"(?:\\.|[^"\\])*"|\\.""")
    fence_length = 0
    pending = None
    start_line = 0
    for line_number, line in enumerate(markdown.splitlines(), 1):
        fence = re.fullmatch(r"\s*(`{3,})([^`]*)", line)
        if fence and not fence_length:
            fence_length = len(fence[1])
        elif fence and len(fence[1]) >= fence_length and not fence[2].strip():
            if pending is not None:
                yield start_line, pending
                pending = None
            fence_length = 0
        elif fence_length:
            comment = next((part for part in shell_parts.finditer(line) if part[1]), None)
            if comment:
                line = line[:comment.start()]
            if pending is None:
                start_line = line_number
                pending = ""
            pending += line.rstrip()
            if pending.endswith("\\"):
                pending = pending[:-1]
                continue
            yield start_line, pending
            pending = None
        else:
            for span in re.finditer(r"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)", line):
                yield line_number, span[2]
    if pending is not None:
        yield start_line, pending


def canonical_invocation(command: str) -> tuple[str, tuple[str, ...]] | None:
    try:
        words = shlex.split(command)
    except ValueError:
        words = command.split()
    if "just" not in words:
        return None

    just_index = words.index("just")
    prefix = words[:just_index]
    assignments = prefix[1:] if prefix[:1] == ["env"] else prefix
    checkout = "owv"
    if prefix and all(re.match(r"[A-Za-z_]\w*=", word) for word in assignments):
        checkout = "isaac"
        words = [f"{word.split('=', 1)[0]}=<image>" for word in assignments] + words[just_index:]
        just_index = len(assignments)

    flag_start = next(
        (index for index in range(just_index + 1, len(words)) if words[index].startswith("-")),
        len(words),
    )
    groups = []
    index = flag_start
    while index < len(words):
        end = index + 1
        if words[index] == "-t" and end < len(words):
            end += 1
        groups.append(words[index:end])
        index = end
    return checkout, tuple(words[:flag_start] + [word for group in sorted(groups) for word in group])


def readme(table_path: Path, readme_path: Path) -> int:
    expected = set()
    for row in read_rows(table_path):
        if "checkout" in row and "kind" in row and isinstance(row.get("command"), str):
            invocation = canonical_invocation(row["command"])
            if invocation is not None:
                expected.add((row["checkout"], invocation[1]))

    found = False
    missing = False
    for line_number, snippet in readme_snippets(readme_path.read_text(encoding="utf-8")):
        command = snippet.strip()
        invocation = canonical_invocation(command)
        if invocation is None:
            continue
        found = True
        if invocation not in expected:
            print(f"{readme_path}:{line_number}: {command} is not in the command table", file=sys.stderr)
            missing = True

    if not found:
        print(f"no commands found in {readme_path}", file=sys.stderr)
        return 2
    return int(missing)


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
    readme_parser = subcommands.add_parser("readme")
    readme_parser.add_argument("table", type=Path)
    readme_parser.add_argument("--readme", type=Path, required=True)
    args = parser.parse_args()
    if args.subcommand == "validate":
        return validate(args.table, args.workflow)
    if args.subcommand == "recipes":
        return recipes(args.table, args.justfile_dir)
    if args.subcommand == "readme":
        return readme(args.table, args.readme)
    return generate(args.table, args.output, args.check)


if __name__ == "__main__":
    sys.exit(main())
