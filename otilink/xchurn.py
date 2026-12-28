#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""xchurn.py —— 回归用：快速建窗/抢焦点/销毁，制造"焦点窗口刚消失"的竞态。

背景（NOTES §82）：otikm 的锁屏看护每 500ms 取焦点窗口 WM_CLASS；
窗口在 XGetInputFocus 与 XGetClassHint 之间被销毁 → BadWindow →
**Xlib 默认错误处理器 exit(1)** → otikm 消失（用户看到"鼠标移动不到 Windows"）。

用法：./xchurn.py [次数]      （默认 500；需要 DISPLAY / XAUTHORITY）
只创建/销毁自己的小窗口，不动用户窗口；本脚本自己装了忽略错误的 handler。
"""
import ctypes
import sys


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 500
    x = ctypes.CDLL("libX11.so.6")
    x.XOpenDisplay.restype = ctypes.c_void_p
    x.XDefaultRootWindow.restype = ctypes.c_ulong
    d = ctypes.c_void_p(x.XOpenDisplay(None))
    if not d.value:
        print("no display")
        return 2
    root = x.XDefaultRootWindow(d)

    # 本脚本自己也必须容忍 BadMatch/BadWindow，否则 churn 到一半就自杀
    handler_t = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p)
    keep = handler_t(lambda dp, ev: 0)
    x.XSetErrorHandler(ctypes.cast(keep, ctypes.c_void_p))

    done = 0
    for _ in range(n):
        w = ctypes.c_ulong(x.XCreateSimpleWindow(d, ctypes.c_ulong(root), 0, 0, 200, 200, 0, 0, 0))
        x.XMapWindow(d, w)
        x.XSync(d, 0)
        x.XSetInputFocus(d, w, 2, 0)      # RevertToParent
        x.XSync(d, 0)
        x.XDestroyWindow(d, w)
        x.XSync(d, 0)
        done += 1
    print("churned %d" % done)
    return 0


if __name__ == "__main__":
    sys.exit(main())
