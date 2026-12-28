/*
 * x11probe.c —— 回归用探针：**X 请求错误不得杀掉进程**（NOTES §82）
 *
 * 背景（2026-11-30 15:48 现场）：otikm 的锁屏看护每 500ms 取焦点窗口 WM_CLASS，
 * 窗口在 XGetInputFocus 与 XGetClassHint 之间被销毁 → BadWindow → **Xlib 默认
 * 错误处理器直接 exit(1)** → otikm 消失 → 用户看到"鼠标移动不到 Windows"。
 * 修复：otix11.c 里装 XSetErrorHandler，忽略错误、按"不是锁屏窗"处理。
 *
 * 本探针是**确定性**断言：对一个绝对不存在的窗口取 WM_CLASS。
 *   修复前：Xlib 打印 `X Error of failed request: BadWindow` 并退出（退出码 1）
 *   修复后：函数返回 0，进程存活
 *
 * 用法：./x11probe      （需要 DISPLAY / XAUTHORITY，在麒麟桌面会话里跑）
 * 退出码：0 = 通过；1 = 没有 X 连接；其它（含 134/139）= 被 Xlib/信号杀掉
 */
#include <stdio.h>

#include "otix11.h"

int otix11_selftest_badwindow(void);

int main(void)
{
    int rc = otix11_selftest_badwindow();
    if (rc == 0) {
        printf("OK: 对不存在的窗口取 WM_CLASS 后进程仍存活（X 错误已被忽略）\n");
        return 0;
    }
    printf("FAIL: 没有可用的 X 连接（rc=%d；检查 DISPLAY/XAUTHORITY）\n", rc);
    return 1;
}
