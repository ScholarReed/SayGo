#!/bin/zsh
# 把已提交的源码导出到公开仓库目录，不带内部文档和只服务文档的脚本。
set -euo pipefail
target="${1:?Usage: Scripts/export-public.sh <public repository folder>}"
root="$(git rev-parse --show-toplevel)"
cd "${root}"
[[ -z "$(git status --porcelain)" ]] || { echo 'Commit or stash local changes first.' >&2; exit 2; }
excluded=(':!0[0-5].*' ':!AGENTS.md' ':!.project-governance.yaml' ':!Scripts/review.mjs')
mkdir -p "${target}"
[[ -d "${target}/.git" ]] || git -C "${target}" init -q -b main
# 只替换上次导出的文件，公开仓库自己的 .git 保持不动。
git -C "${target}" ls-files -z | (cd "${target}" && xargs -0 rm -f)
git archive --format=tar HEAD -- . "${excluded[@]}" | tar -x -C "${target}"
git -C "${target}" add -A
git -C "${target}" status --short | wc -l | xargs echo 'Changed files:'
