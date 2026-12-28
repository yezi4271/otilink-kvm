#!/bin/bash
# xerrreg.sh —— X 请求错误不得杀掉 otikm（NOTES §82）
#
# 为什么需要（2026-11-30 15:48 现场）：
#   用户报「鼠标移动不到 Windows」。`pgrep -x otikm` = 0；`/tmp/rk.log` 末尾是
#     X Error of failed request:  BadWindow (invalid Window parameter)
#       Major opcode of failed request:  20 (X_GetProperty)
#   锁屏看护每 500ms 取焦点窗口 WM_CLASS，窗口恰好在两次请求之间被销毁 →
#   **Xlib 默认错误处理器 exit(1)** → 键鼠转发进程直接没了。
#   修复：otix11.c 装 XSetErrorHandler（忽略错误），并把"取不到属性"当作"不是锁屏窗"。
#
# 断言（前两条确定性、第三条冒烟）：
#   1) otikm 在跑（并给出实例数）
#   2) `x11probe`：对**不存在的窗口**取 WM_CLASS，进程必须活着返回 0
#      （修复前：Xlib 打印 BadWindow 并 exit 1 —— 这条能直接抓住回归）
#   3) 500 次"建窗 → 抢焦点 → 销毁"后，otikm 仍是 1 个实例，`rk.log` 无新增 X Error
#
# 用法：./xerrreg.sh     约 15 秒
set -u
. "$(dirname "${BASH_SOURCE[0]}")/../tools/lib.sh"

XD='DISPLAY=:0 XAUTHORITY=$HOME/.Xauthority'

echo "=== 1/3 前提 ==="
N=$(kssh 'pgrep -x otikm | wc -l' | tr -d ' ')
[ "$N" = "1" ] && ok "otikm 在跑（1 个实例）" || bad "otikm 实例数=$N（应为 1；没有转发者时鼠标当然过不去）"
khave 'test -f ~/otilink/x11probe.c' && ok "探针源码在位（x11probe.c）" \
    || bad "缺 ~/otilink/x11probe.c（先 tools/gate.sh --deploy-kylin）"
khave 'test -f ~/otilink/xchurn.py' && ok "churn 脚本在位（xchurn.py）" \
    || bad "缺 ~/otilink/xchurn.py（先 tools/gate.sh --deploy-kylin）"

echo "=== 2/3 确定性断言：对不存在的窗口取 WM_CLASS ==="
if kssh 'cd ~/otilink && make x11probe >/dev/null 2>&1 && test -x ./x11probe' >/dev/null 2>&1; then
    ok "x11probe 已编译"
else
    bad "x11probe 编译失败（看 make x11probe 的输出）"
fi
OUT=$(kssh "$XD ~/otilink/x11probe" 2>/dev/null); RC=$?
[ -n "$OUT" ] && info "$OUT"
if [ "$RC" -eq 0 ] && printf '%s' "$OUT" | grep -q '^OK:'; then
    ok "BadWindow 被忽略、进程存活（修复生效）"
else
    bad "x11probe 失败（rc=$RC）：Xlib 默认 handler 又把进程杀了"
fi

echo "=== 3/3 冒烟：500 次建窗/抢焦点/销毁 ==="
E0=$(kssh 'grep -ac "X Error" /tmp/rk.log 2>/dev/null' | tr -d ' ')
[ -n "$E0" ] || E0=0
COUT=$(kssh "$XD python3 ~/otilink/xchurn.py 500" 2>/dev/null | tail -1)
info "$COUT"
sleep 1
N2=$(kssh 'pgrep -x otikm | wc -l' | tr -d ' ')
[ "$N2" = "1" ] && ok "churn 后 otikm 仍为 1 个实例" || bad "churn 后 otikm 实例数=$N2（进程被 X 错误杀了？）"
E1=$(kssh 'grep -ac "X Error" /tmp/rk.log 2>/dev/null' | tr -d ' ')
[ -n "$E1" ] || E1=0
if [ "$E1" = "$E0" ]; then
    ok "rk.log 没有新增 X Error（$E0 → $E1）"
else
    bad "rk.log 新增 X Error（$E0 → $E1）"
fi

summary "X 错误健壮性回归（xerrreg）"
