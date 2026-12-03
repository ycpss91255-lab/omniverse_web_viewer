#!/usr/bin/env bash
#
# check_no_gitlink_overlay.sh -- git index 不得追蹤 gitlink（owv#221，Refs #191 項目 2）。
#
# owv#156 移除 src submodule 後，這裡讀 git index（不是工作樹）確認沒有任何
# mode 160000 的 gitlink 被追蹤。ctx-listing stage 只看工作樹頂層名稱，
# 看不到未 checkout 的 gitlink。同樣檢查 overlay/ 下與任意深度的 .gitmodules 是否被追蹤。
#
# 用法：check_no_gitlink_overlay.sh [repo]    （repo 預設為目前目錄）
#
# Exit code：
#   0  乾淨
#   1  有違規（每個違規路徑印一行 ::error::tracked <kind>: <path>）
#   2  repo 不是 git repo 或 git 讀取失敗（fail-closed，不當作乾淨）

set -euo pipefail

main() {
  local repo="${1:-.}"
  local violations=0
  local path

  if ! git -C "${repo}" rev-parse --git-dir > /dev/null 2>&1; then
    echo "::error::not a git repository: ${repo}" >&2
    return 2
  fi

  while IFS= read -r path; do
    echo "::error::tracked gitlink: ${path}" >&2
    violations=$((violations + 1))
  done < <(git -C "${repo}" ls-files -s | awk -F'\t' '{ split($1, f, " "); if (f[1] == "160000") print $2 }')

  while IFS= read -r path; do
    echo "::error::tracked overlay: ${path}" >&2
    violations=$((violations + 1))
  done < <(git -C "${repo}" ls-files -- overlay)

  while IFS= read -r path; do
    echo "::error::tracked .gitmodules: ${path}" >&2
    violations=$((violations + 1))
  done < <(git -C "${repo}" ls-files -- ':(glob)**/.gitmodules')

  if (( violations > 0 )); then
    return 1
  fi
  echo "OK: no tracked gitlink, overlay or .gitmodules"
}

main "$@"
