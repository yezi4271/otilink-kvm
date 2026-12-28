#!/bin/bash
# test-gate.sh —— 门禁自测：在临时副本里故意制造违规，确认 doccheck.sh 能拦住
#
# 每个用例复制一份工作树（不含 .git），破坏一个已有关卡，断言 doccheck 返回非零且出错文字符合预期。
# 只测无硬件静态门禁；真机档位不在此脚本范围内。
set -u

RE_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d /tmp/otilink-gate-selftest.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  [PASS] %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf '  [FAIL] %s\n' "$*"; }

make_copy() {                                  # make_copy <name> -> 打印副本 re/ 路径
    local name=$1 root="$WORK/$1"
    mkdir -p "$root/re"
    ( cd "$RE_DIR" && tar --exclude=.git --exclude=__pycache__ --exclude='*.o' --exclude='portable/dist' -cf - . ) \
        | tar -xf - -C "$root/re"
    printf '%s' "$root/re"
}

expect_fail() {                                # expect_fail <用例名> <副本 re 路径> <期望输出片段>
    local name=$1 dir=$2 pat=$3 out rc
    out=$(cd "$dir/tools" && GATE_JSON="$WORK/report-$name.json" ./doccheck.sh 2>&1)
    rc=$?
    if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q -- "$pat"; then
        ok "$name：负向改动被拦截（rc=$rc，命中「$pat」）"
    else
        bad "$name：doccheck 没有按预期失败（rc=$rc，期望命中「$pat」）"
        printf '%s\n' "$out" | tail -10 | sed 's/^/    /'
    fi
}

echo "== 用例 1：.ps1 丢 BOM =="
d=$(make_copy bom)
f=$(find "$d/windows" -maxdepth 1 -name '*.ps1' | sort | head -1)
python3 - "$f" <<'PY'
import sys
p = sys.argv[1]
b = open(p, "rb").read()
if b.startswith(b"\xef\xbb\xbf"):
    open(p, "wb").write(b[3:])
PY
expect_fail "bom" "$d" "缺 UTF-8 BOM"

echo "== 用例 2：新增未注册的回归脚本 =="
d=$(make_copy unregistered)
printf '#!/bin/sh\necho fake\n' > "$d/otilink/fake-check.sh"
chmod +x "$d/otilink/fake-check.sh"
expect_fail "unregistered" "$d" "没被 gate.sh 注册"

echo "== 用例 3：known-issues 过期 =="
d=$(make_copy expired)
printf 'fakeknown = owner=test; expires=2000-01-01; NOTES fake\n' >> "$d/tools/known-issues.txt"
expect_fail "expired" "$d" "已过期"

echo "== 用例 4：AGENTS 引用不存在的路径 =="
d=$(make_copy missing-path)
printf '\nre/no-such-file-for-selftest\n' >> "$d/AGENTS.md"
expect_fail "missing-path" "$d" "引用了不存在的路径"

echo "== 用例 5：Makefile 二进制漏出 .gitignore =="
d=$(make_copy missing-ignore)
sed -i '/^otilink\/x11probe$/d' "$d/.gitignore"
expect_fail "missing-ignore" "$d" "缺少编译产物"

printf '\n== 门禁自测汇总 ==\n  PASS=%s  FAIL=%s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] && exit 0
[ "$FAIL" -gt 255 ] && exit 255
exit "$FAIL"
