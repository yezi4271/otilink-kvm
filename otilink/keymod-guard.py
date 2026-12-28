#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""keymod-guard.py —— 卡键自愈：X 说按着、内核说没按的修饰键，1 秒内自动松开。

为什么需要（NOTES §80 / §81）：
  otikm 用 EVIOCGRAB 独占键盘期间，X server 收不到任何事件。若某个修饰键在独占
  **之前**按下、在独占**期间**抬起，X 永远看不到那次抬起 —— 之后所有字母键都被当成
  Ctrl/Alt/Super 组合键（密码框打不出字、终端里全是快捷键），而 CapsLock 灯仍正常。
  2026-11-26 与 2026-11-30 两次现场都是 `KEYS_DOWN: 133(Super_L)` 残留。
  Windows 侧 otiagent2 早有 down+up 自愈（RUNBOOK §15.2），Linux 侧此前没有。

判据（差分，不看绝对状态）：
  X 的按键位图     —— XQueryKeymap（libX11）
  内核的按键位图   —— 每把本机键盘的 EVIOCGKEY（KEY_CNT=768 bit = 96 字节）
  对每个修饰键：X 说按着、**所有**键盘设备都说没按，连续 N 次采样 → 判定残留。
  内核也按着 = 用户真的按着（或键卡死），**不动**。

只处理修饰键（左右 Ctrl/Shift/Alt/Super）：
  它们是"一个字都打不出"的元凶；普通字符键误判成本更高（按下瞬间的内核/X 时序差）。

用法：
  ./keymod-guard.py                 前台跑（调试）
  ./keymod-guard.py --daemon        后台化（run-kylin.sh 用；内部 setsid + flock 单实例）
  ./keymod-guard.py --once          只对账一轮，有残留就清（急救 / 回归）
  ./keymod-guard.py --selftest-inject Super_L   注入一个"只按下不抬起"的修饰键（回归用）

退出码：0 正常；2 没有 DISPLAY；3 找不到可读的键盘设备；4 --once 发现残留并已清
"""

import argparse
import ctypes
import fcntl
import glob
import os
import signal
import sys
import time

# ---------------------------------------------------------------- 常量
EVIOCGKEY = 0x80604518          # _IOC(_IOC_READ, 'E', 0x18, KEY_CNT/8 = 768/8 = 96)
KEY_BITS = 96                   # KEY_CNT = KEY_MAX(0x2ff)+1 = 768 bit
XKEY_LEN = 32                   # XQueryKeymap 固定 32 字节（256 个 X keycode）

# (X keycode, 内核 keycode, 名字) —— evdev 键盘 X keycode = 内核 keycode + 8
MODS = [
    (37, 29, "Ctrl_L"),       # KEY_LEFTCTRL
    (50, 42, "Shift_L"),      # KEY_LEFTSHIFT
    (62, 54, "Shift_R"),      # KEY_RIGHTSHIFT
    (64, 56, "Alt_L"),        # KEY_LEFTALT
    (105, 97, "Ctrl_R"),      # KEY_RIGHTCTRL
    (108, 100, "Alt_R"),      # KEY_RIGHTALT
    (133, 125, "Super_L"),    # KEY_LEFTMETA
    (134, 126, "Super_R"),    # KEY_RIGHTMETA
]

DEFAULT_LOG = "/tmp/otilink-keymod-guard.log"


# ---------------------------------------------------------------- 日志
def log(msg, path=DEFAULT_LOG):
    line = "%s %s\n" % (time.strftime("%F %T"), msg)
    try:
        if os.path.exists(path) and os.path.getsize(path) > 1024 * 1024:
            os.replace(path, path + ".old")
        with open(path, "a", encoding="utf-8") as f:
            f.write(line)
    except OSError:
        pass
    if sys.stdout.isatty():
        sys.stdout.write(line)
        sys.stdout.flush()


# ---------------------------------------------------------------- X
class X:
    def __init__(self):
        self.x11 = ctypes.CDLL("libX11.so.6")
        self.x11.XOpenDisplay.restype = ctypes.c_void_p
        self.x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
        self.dpy = self.x11.XOpenDisplay(None)
        if not self.dpy:
            raise RuntimeError("XOpenDisplay 失败（DISPLAY/XAUTHORITY？）")
        self.x11.XQueryKeymap.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
        self.x11.XSync.argtypes = [ctypes.c_void_p, ctypes.c_int]
        self.xtst = ctypes.CDLL("libXtst.so.6")
        self.xtst.XTestFakeKeyEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint,
                                                ctypes.c_int, ctypes.c_ulong]

    def keymap(self):
        buf = ctypes.create_string_buffer(XKEY_LEN)
        self.x11.XQueryKeymap(ctypes.c_void_p(self.dpy), buf)
        return buf.raw

    def release(self, xcode):
        self.xtst.XTestFakeKeyEvent(ctypes.c_void_p(self.dpy), xcode, 0, 0)
        self.x11.XSync(ctypes.c_void_p(self.dpy), 0)

    def press(self, xcode):
        self.xtst.XTestFakeKeyEvent(ctypes.c_void_p(self.dpy), xcode, 1, 0)
        self.x11.XSync(ctypes.c_void_p(self.dpy), 0)


def xbit(raw, code):
    return 1 if (raw[code // 8] & (1 << (code % 8))) else 0


# ---------------------------------------------------------------- 键盘设备
def find_devices(explicit=None):
    if explicit:
        cands = list(explicit)
    else:
        cands = []
        for pat in ("/dev/input/by-id/*-event-kbd", "/dev/input/by-path/*-event-kbd"):
            cands += glob.glob(pat)
    seen, out = set(), []
    for p in cands:
        try:
            rp = os.path.realpath(p)
        except OSError:
            continue
        if rp in seen or not os.path.exists(rp):
            continue
        seen.add(rp)
        out.append(p)
    return out


def kbd_state(dev):
    """返回 (fd, 96 字节按键位图)；失败返回 (None, None)。"""
    try:
        fd = os.open(dev, os.O_RDONLY | os.O_NONBLOCK)
    except OSError:
        return None, None
    buf = bytearray(KEY_BITS)
    try:
        fcntl.ioctl(fd, EVIOCGKEY, buf)
    except OSError:
        os.close(fd)
        return None, None
    return fd, bytes(buf)


def kbit(raw, code):
    return 1 if (raw[code // 8] & (1 << (code % 8))) else 0


# ---------------------------------------------------------------- 主逻辑
def reconcile(x, devs, threshold, act=True, state=None):
    """对账一轮。返回本轮判定为残留并（若 act）已松开的 [(xcode, name)]。"""
    if state is None:
        state = {}
    raw_x = x.keymap()
    kstates = []
    for d in devs:
        fd, buf = kbd_state(d)
        if fd is None:
            continue
        kstates.append(buf)
        os.close(fd)
    if not kstates:
        raise RuntimeError("所有键盘设备都读不到按键状态")

    cleared = []
    for xcode, kcode, name in MODS:
        x_down = xbit(raw_x, xcode)
        k_down = any(kbit(buf, kcode) for buf in kstates)
        if x_down and not k_down:
            state[xcode] = state.get(xcode, 0) + 1
        else:
            state.pop(xcode, None)

    for xcode, kcode, name in MODS:
        if state.get(xcode, 0) >= threshold:
            if act:
                x.release(xcode)
            cleared.append((xcode, name))
            state.pop(xcode, None)
    return cleared


def daemonize():
    if os.fork() > 0:
        os._exit(0)
    os.setsid()
    if os.fork() > 0:
        os._exit(0)
    devnull = os.open(os.devnull, os.O_RDWR)
    for fd in (0, 1, 2):
        os.dup2(devnull, fd)


def single_instance():
    path = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp",
                        "otilink-keymod-guard.lock")
    f = open(path, "a+")
    try:
        fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return None
    f.seek(0)
    f.truncate()
    f.write(str(os.getpid()) + "\n")
    f.flush()
    return f


def main():
    ap = argparse.ArgumentParser(description="X 卡键自愈看护（NOTES §81）")
    ap.add_argument("--interval", type=float, default=0.3, help="采样间隔秒（默认 0.3）")
    ap.add_argument("--threshold", type=int, default=3,
                    help="连续多少次采样判残留（默认 3 ≈ 1s）")
    ap.add_argument("--once", action="store_true", help="只对账一轮就退出（threshold 自动=1）")
    ap.add_argument("--daemon", action="store_true", help="后台化")
    ap.add_argument("--device", action="append", help="指定键盘 event 设备（可多次）")
    ap.add_argument("--log", default=DEFAULT_LOG)
    ap.add_argument("--selftest-inject", metavar="MOD",
                    help="测试用：只按下不抬起一个修饰键（Ctrl_L/Shift_L/Alt_L/Super_L…）")
    ap.add_argument("--dump", action="store_true",
                    help="打印 X 与内核的修饰键状态后退出（探针；判据：X 按着但内核没按 = 残留）")
    args = ap.parse_args()
    if args.once:
        args.threshold = 1

    try:
        x = X()
    except RuntimeError as e:
        sys.stderr.write("keymod-guard: %s\n" % e)
        return 2

    if args.selftest_inject:
        want = args.selftest_inject.upper()
        for xcode, kcode, name in MODS:
            if name.upper() == want:
                x.press(xcode)
                log("SELFTEST 注入 %s 按下（不抬起）" % name, args.log)
                return 0
        sys.stderr.write("未知修饰键：%s\n" % args.selftest_inject)
        return 2

    devs = find_devices(args.device)
    if not devs:
        sys.stderr.write("keymod-guard: 找不到键盘设备（/dev/input/by-id/*-event-kbd）\n")
        return 3

    if args.dump:
        raw_x = x.keymap()
        states = []
        for d in devs:
            fd, buf = kbd_state(d)
            if fd is None:
                print("device %-70s 读不到" % d)
                continue
            states.append(buf)
            os.close(fd)
            print("device %s" % d)
        bad = []
        for xcode, kcode, name in MODS:
            xd = xbit(raw_x, xcode)
            kd = any(kbit(b, kcode) for b in states)
            print("  %-8s X=%d 内核=%d%s" % (name, xd, kd,
                                            "   ← 残留（X 说按着、内核说没按）"
                                            if xd and not kd else ""))
            if xd and not kd:
                bad.append(name)
        print("STUCK:" + (",".join(bad) if bad else " none"))
        return 0

    if args.once:
        # 急救/回归：一次性对账，**不占 flock**（否则 daemon 在跑时 --once 会静默失效）
        cleared = reconcile(x, devs, 1, act=True)
        for xcode, name in cleared:
            log("已松开残留修饰键 %s（X keycode %d；--once）" % (name, xcode), args.log)
        return 4 if cleared else 0

    if args.daemon:
        daemonize()
    lock = single_instance()
    if lock is None:
        return 0            # 已有实例，静默退出

    stop = {"v": False}

    def on_sig(sig, frm):
        stop["v"] = True
    for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(s, on_sig)

    log("start: pid=%d interval=%.2fs threshold=%d devices=%s"
        % (os.getpid(), args.interval, args.threshold, ",".join(devs)), args.log)

    state = {}
    while not stop["v"]:
        try:
            cleared = reconcile(x, devs, args.threshold, act=True, state=state)
            for xcode, name in cleared:
                log("已松开残留修饰键 %s（X keycode %d；X 说按着、内核说没按）"
                    % (name, xcode), args.log)
        except RuntimeError as e:
            log("警告：%s（2s 后重试）" % e, args.log)
            time.sleep(2)
            continue
        time.sleep(args.interval)
    log("stop: 收到信号退出", args.log)
    return 0


if __name__ == "__main__":
    sys.exit(main())
