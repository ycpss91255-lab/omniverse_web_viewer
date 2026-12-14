#!/usr/bin/env python3
"""從 GitHub merge queue ref 取得 Tier B 證據對應的 PR 編號。"""

import argparse
import re
import sys

QUEUE_REF = re.compile(
    r"^(?:refs/heads/)?gh-readonly-queue/main/pr-([1-9][0-9]*)-([0-9a-f]+)$"
)


def parse_queue_ref(ref: str) -> int | None:
    """解析 main 的 merge queue ref。

    Args:
        ref: 可帶有 refs/heads/ 前綴的 Git ref。

    Returns:
        符合格式時回傳 PR 編號，否則回傳 None。
    """
    match = QUEUE_REF.fullmatch(ref)
    return int(match[1]) if match else None


def main(argv: list[str] | None = None) -> int:
    """執行命令列指定的子命令並回傳結束狀態。"""
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    parse_ref = subparsers.add_parser("parse-ref")
    parse_ref.add_argument("ref")
    args = parser.parse_args(argv)

    pr_number = parse_queue_ref(args.ref)
    if pr_number is not None:
        print(pr_number)
    return 0


if __name__ == "__main__":
    sys.exit(main())
