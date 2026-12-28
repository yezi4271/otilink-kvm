#!/bin/bash
# keymodreg.sh —— 卡键自愈回归：X 里残留的修饰键必须被 keymod-guard 在数秒内松开
#
# 为什么需要它（2026-11-26 / 2026-11-30 两次现场，NOTES §80/§81）：
#   报障是「麒麟键盘无法输入」。实测键盘硬件、内核上报、X 焦点、锁屏程序全都正常，
#   真因是 **X server 里一个修饰键停在"按下"**（两次都是 `Super_L`）：
#   otikm 用 EVIOCGRAB 独占键盘期间 X 收不到事件，若某键在独占前按下、独占期间抬起，
#   X 永远等不到那次抬起 → 之后每个字母都成了 Ctrl/Alt/Super 组合键（密码框一个字打不出），
#   而 CapsLock 灯照常亮 —— 极具误导性。
#
# 本回归（**不动用户真键鼠**，全部用 XTest 注入；流程序列化，避免看护抢在观测前松开）：
#   1) 看护脚本与 X 访问前提
#   2) 看护在跑（pid 取自 flock 文件）
#   3) 先停看护 → 注入一个「只按下不抬起」的 Super_L → --dump 必须报残留
#   4) 再拉起看护 → 必须 ≤6s 松开（--dump 回到 STUCK: none）
#   5) 日志有「已松开残留修饰键 Super_L」证据行、X 侧收尾干净、看护仍活着
#
# 用法：./keymodreg.sh    约 12 秒
set -u
. "$(dirname "${BASH_SOURCE[0]}")/../tools/lib.sh"

# 注意：整串给麒麟侧展开（$HOME 是麒麟的），所以用单引号
XD='DISPLAY=:0 XAUTHORITY=$HOME/.Xauthority'
LOCK='${XDG_RUNTIME_DIR:-/tmp}/otilink-keymod-guard.lock'
START_GUARD='cd ~/otilink && DISPLAY=:0 XAUTHORITY=$HOME/.Xauthority setsid -f nohup ./keymod-guard.py --daemon >/tmp/keymod-guard.out 2>&1 </dev/null'

dump() { kssh "$XD python3 ~/otilink/keymod-guard.py --dump" 2>/dev/null; }
guard_pid() { kssh "cat $LOCK 2>/dev/null" | tr -d ' '; }

echo "=== 1/5 前提 ==="
khave 'test -x ~/otilink/keymod-guard.py' \
    && ok "看护脚本在位且可执行（~/otilink/keymod-guard.py）" \
    || bad "缺 ~/otilink/keymod-guard.py（先 tools/gate.sh --deploy-kylin）"
if dump | grep -q 'STUCK:'; then
    ok "X 可访问（--dump 正常输出）"
else
    bad "--dump 跑不起来（DISPLAY/XAUTHORITY，或缺 libX11/libXtst）"
fi

echo "=== 2/5 看护状态 ==="
PID=$(guard_pid)
HAVE=no
if [ -n "$PID" ] && kssh "kill -0 $PID" >/dev/null 2>&1; then
    HAVE=yes; ok "看护在跑（pid=$PID）"
else
    warn "看护没在跑（本回归会自己拉起）"
fi

echo "=== 3/5 停看护 → 注入残留（保证能被观测到）==="
if [ "$HAVE" = yes ]; then
    kssh "kill $PID" >/dev/null 2>&1
    DEAD=no
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        kssh "kill -0 $PID" >/dev/null 2>&1 || { DEAD=yes; break; }
        sleep 0.3
    done
    [ "$DEAD" = yes ] && ok "看护已停（pid=$PID）" || bad "看护没停下来（pid=$PID 还活着）"
fi
kssh "$XD python3 ~/otilink/keymod-guard.py --selftest-inject Super_L" >/dev/null 2>&1
D=$(dump)
printf '%s\n' "$D" | sed 's/^/      /'
if printf '%s\n' "$D" | grep -q 'Super_L.*X=1.*内核=0'; then
    ok "Super_L 已注入成「X 说按着、内核说没按」（看护停着，所以能观测到）"
else
    bad "注入没生效（--selftest-inject 失败？）"
fi

echo "=== 4/5 拉起看护 → 必须 ≤6s 自愈 ==="
kssh "$START_GUARD" >/dev/null 2>&1
sleep 1
NPID=$(guard_pid)
if [ -n "$NPID" ] && kssh "kill -0 $NPID" >/dev/null 2>&1; then
    ok "看护已拉起（pid=$NPID）"
else
    bad "看护拉不起来（看 /tmp/keymod-guard.out）"
fi
N=0; CLEARED=no
while [ "$N" -lt 12 ]; do
    N=$((N + 1))
    sleep 0.5
    if dump | grep -q 'STUCK: none'; then CLEARED=yes; break; fi
done
if [ "$CLEARED" = yes ]; then
    ok "看护在 ≤$((N * 500))ms 内松开（STUCK: none）"
else
    bad "6s 内没松开（看护没跑 / 阈值不对）"
fi

echo "=== 5/5 证据与收尾 ==="
EVID=$(kssh 'grep -a "已松开残留修饰键 Super_L" /tmp/otilink-keymod-guard.log 2>/dev/null | tail -1')
if [ -n "$EVID" ]; then
    ok "日志有证据行"
    info "$EVID"
else
    bad "日志里没有「已松开残留修饰键 Super_L」"
fi
dump | grep -q 'STUCK: none' && ok "收尾：X 侧已无残留修饰键" || bad "收尾仍残留（用户可能真的按着某个键；松开后重跑）"
kssh "kill -0 $NPID" >/dev/null 2>&1 && ok "收尾：看护仍在运行" || bad "收尾：看护不在运行"

summary "卡键自愈回归（keymodreg）"
