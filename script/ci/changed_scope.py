#!/usr/bin/env python3
"""判斷這次 CI 要不要建置、啟動 runtime 和跑 Tier B（#106，對齊 isaac#434）。

依序輸出 `viewer=true|false` 和 `build=true|false` 各一行，給 `changes`
job 寫進 $GITHUB_OUTPUT。`viewer` 供 runtime-boot 和 Tier B 使用，
`build` 決定是否執行託管建置。

規則：
  - pull_request 和 merge_group 以外的事件：兩個輸出都是 true。
  - pull_request 與 merge_group（merge queue 裡的一筆，#109）：只要有任何
    一個變更的檔案不是文件，兩個輸出都是 true。文件指 `*.md`、
    `doc/` 底下、`LICENSE`。若只改文件，`viewer` 是 false，且只有改到
    `README.md`、`doc/test/commands.toml` 或 `doc/test/COMMANDS.md` 時
    `build` 才是 true。
  - 沒有變更檔案或拿不到 base / head 時，兩個輸出都是 true。

Tier B 不在 PR 上跑（#142，org 第 4 層規範），它的範圍判斷只在
merge_group 上生效。

只有一種情況會讓 job 失敗：`git diff` 本身失敗。那時候 `changes` 不是
success，`gate` 會因此失敗，Tier B 則被跳過 -- 不會被誤判成「通過」。

環境變數：
  EVENT_NAME  github.event_name
  BASE_SHA    pull_request.base.sha 或 merge_group.base_sha
  HEAD_SHA    pull_request.head.sha 或 merge_group.head_sha
"""

import os
import subprocess
import sys

DOC_SUFFIXES = (".md",)
DOC_PREFIXES = ("doc/",)
DOC_FILES = ("LICENSE",)
BUILD_INPUTS = ("README.md", "doc/test/commands.toml", "doc/test/COMMANDS.md")
# 依變更範圍選擇的事件；其他事件一律全跑。
SCOPED_EVENTS = ("pull_request", "merge_group")


def is_doc(path):
    """True when PATH is documentation only, so changing it needs no picture."""
    return (
        path.endswith(DOC_SUFFIXES)
        or path.startswith(DOC_PREFIXES)
        or path in DOC_FILES
    )


def changed_files(base, head):
    """Files changed between the merge base of BASE and HEAD, and HEAD."""
    out = subprocess.run(
        ["git", "diff", "--name-only", f"{base}...{head}"],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    return [line for line in out.splitlines() if line.strip()]


def main():
    event = os.environ.get("EVENT_NAME", "")
    base = os.environ.get("BASE_SHA", "")
    head = os.environ.get("HEAD_SHA", "")
    try:
        files = changed_files(base, head) if event in SCOPED_EVENTS and base and head else []
    except subprocess.CalledProcessError as exc:
        print(f"changed_scope: git diff failed: {exc.stderr.strip()}",
              file=sys.stderr)
        return 1
    viewer = not files or any(not is_doc(path) for path in files)
    build = viewer or any(path in BUILD_INPUTS for path in files)
    print(f"viewer={'true' if viewer else 'false'}")
    print(f"build={'true' if build else 'false'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
