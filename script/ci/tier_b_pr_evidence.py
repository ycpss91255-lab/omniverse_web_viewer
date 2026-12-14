#!/usr/bin/env python3
"""解析 Tier B 證據對應的 PR 編號並產生驗收留言。"""

import argparse
import json
import math
from pathlib import Path
import re
import sys

QUEUE_REF = re.compile(
    r"^(?:refs/heads/)?gh-readonly-queue/main/pr-([1-9][0-9]*)-([0-9a-f]+)$"
)
RESULT_LABELS = {"success": "成功", "failure": "失敗", "cancelled": "取消"}
UNAVAILABLE = "不可用"


def parse_queue_ref(ref: str) -> int | None:
    """解析 main 的 merge queue ref。

    Args:
        ref: 可帶有 refs/heads/ 前綴的 Git ref。

    Returns:
        符合格式時回傳 PR 編號，否則回傳 None。
    """
    match = QUEUE_REF.fullmatch(ref)
    return int(match[1]) if match else None


def format_stats(path: Path) -> tuple[str, str, str, str]:
    """讀取並格式化留言所需的畫面統計。

    Args:
        path: 畫面統計 JSON 檔案的路徑。

    Returns:
        解析度、平均亮度、亮區比例與區塊比例。任一欄位無效時皆回傳不可用。
    """
    unavailable = (UNAVAILABLE, UNAVAILABLE, UNAVAILABLE, UNAVAILABLE)
    try:
        stats = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError, RecursionError):
        return unavailable

    if not isinstance(stats, dict):
        return unavailable

    width, height = stats.get("width"), stats.get("height")
    metrics = [stats.get(key) for key in ("meanLuma", "brightFraction", "patchFraction")]
    if type(width) is not int or type(height) is not int or not all(
        type(value) is int or (type(value) is float and math.isfinite(value))
        for value in metrics
    ):
        return unavailable

    mean_luma, bright_fraction, patch_fraction = metrics
    return f"{width} x {height}", repr(mean_luma), repr(bright_fraction), repr(patch_fraction)


def main(argv: list[str] | None = None) -> int:
    """執行命令列指定的子命令並回傳結束狀態。"""
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    parse_ref = subparsers.add_parser("parse-ref")
    parse_ref.add_argument("ref")
    render = subparsers.add_parser("render")
    render.add_argument("--result", choices=RESULT_LABELS, required=True)
    render.add_argument("--stats", type=Path, required=True)
    render.add_argument("--artifact-url", required=True)
    render.add_argument("--run-url", required=True)
    args = parser.parse_args(argv)

    if args.command == "render":
        resolution, mean_luma, bright_fraction, patch_fraction = format_stats(args.stats)
        artifact = f"[下載驗收產物]({args.artifact_url})" if args.artifact_url else UNAVAILABLE
        print(
            f"### Tier B 視覺驗收：{RESULT_LABELS[args.result]}\n\n"
            f"- 解析度：{resolution}\n"
            f"- 平均亮度：{mean_luma}\n"
            f"- 亮區比例：{bright_fraction}\n"
            f"- 區塊比例：{patch_fraction}\n"
            f"- 驗收產物：{artifact}\n"
            f"- 工作流程：[查看執行紀錄]({args.run_url})"
        )
        return 0

    pr_number = parse_queue_ref(args.ref)
    if pr_number is not None:
        print(pr_number)
    return 0


if __name__ == "__main__":
    sys.exit(main())
