#!/bin/bash
# install-hooks.sh —— 把 tools/hooks/pre-push 链接进当前仓库的 .git/hooks
set -eu
RE_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SRC="$RE_DIR/tools/hooks/pre-push"
HOOKS=$(cd "$RE_DIR" && git rev-parse --git-path hooks)
case "$HOOKS" in
    /*) ;;
    *) HOOKS="$RE_DIR/$HOOKS" ;;
esac
mkdir -p "$HOOKS"
chmod +x "$SRC"
ln -sf "$SRC" "$HOOKS/pre-push"
echo "已安装 pre-push -> $SRC"
echo "跳过方式：GATE_SKIP_HOOK=1 git push（请自行说明原因）"
