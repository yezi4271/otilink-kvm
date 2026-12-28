# OTiLink —— 对拷线键鼠共享（麒麟 ⇄ Windows）

把一根 **OTi/瀚邦 USB2.0 对拷线**（`0ea0:2213`）变成真 KVM：一套键鼠、一份剪贴板在两台机器间切换，并支持双向大文件传输。**不需要网络**；按拓扑运行，被驱动侧无需安装键鼠代理。

> 本文件只做当前概览。规则与门禁看 [`../AGENTS.md`](../AGENTS.md)，当前状态与欠账看 [`../HANDOFF.md`](../HANDOFF.md)，排障看 [`../RUNBOOK.md`](../RUNBOOK.md)（先看 §19），事故与证据看 [`../NOTES.md`](../NOTES.md)，线缆协议看 [`../PROTOCOL.md`](../PROTOCOL.md)。

## 当前能力

- 键鼠共享，支持两种拓扑（见下表）；任何时刻只有一个主控（L17）。
- 剪贴板双向：文本 / 图片 / 文件；短内容与突发传输有已知边界，见 `HANDOFF.md` 与 `NOTES.md`。
- 大文件分片传输（目标 ≤500MB），双向、带校验；实现见 `otixfer.c`。
- 卡键自愈、SOS 救援守卫、线缆拔插自愈、X 请求错误不杀进程等保护与回归脚本。
- 免安装绿色包见 [`../portable/`](../portable/README.md)。

## 拓扑

| 拓扑 | 键鼠插在哪 | 麒麟侧 | Windows 侧 | 收回控制权 |
|---|---|---|---|---|
| **A** | Windows | `otikm --return-on-edge`（被驱动，HID） | `otiagent2.exe --edge right`（主控） | 指针推向 Windows 方向边缘并保持 |
| **B** | 麒麟 | `otikm --inject --grab`（主控） | 键鼠零软件（剪贴板代理仍运行） | 鼠标推回入口边并继续推（回程手势） |

**收回控制权不使用热键**（用户明确要求，热键会撞 IDE/窗管；L8）；收起/收回只走回程手势或下方急救命令。
`run-kylin.sh` 会按本机有无键鼠自动判断主控/被驱动角色。

## 快速开始

```sh
# Linux（麒麟 / Ubuntu / Debian 系）
sudo sh install-kylin.sh          # udev 规则 + 用户组 + uinput + 默认配置
# 注销并重新登录（组变更只在登录时生效）
./otikm --doctor                  # 自检
./run-kylin.sh                    # 启动

# Windows（被控端脚本部署）
cd ../windows && ./deploy.sh --restart      # 剪贴板代理
cd ../windows && ./deploy.sh --restart-km   # 键鼠代理（拓扑 A）
```

改代码 / 部署前先按 `../AGENTS.md` §0 跑门禁：`cd ../tools && ./gate.sh --pre`，改完按 §5 矩阵选档并贴报告。

### 卡住时的急救

1. 拓扑 B：把鼠标往**右（朝 Windows）**推回麒麟形成回程手势。
2. Linux 终端 `pkill -x otikm`（退出即释放占用；**不要用 `pkill -f`**，L11）。
3. 完全无反应：拔插对拷线重置会话，再重启两端代理。
4. 指针卡在对端且本机可用：用 `deploy.sh --restart-km` / 按 `RUNBOOK §19` 定层；细节见 `RUNBOOK`。

## 构建与测试

```sh
# 单测与本地套件（不需要硬件）
make -j4 all
./coretest
cd ../tools && ./gate.sh --static && ./gate.sh --local
```

需要真机的回归脚本（`clipreg.sh` / `hwtest.sh` / `xferreg.sh` / `kmbret.sh` / `kbdexcl.sh` 等）由 `../tools/gate.sh` 的 `--hw-*` 档位调用，清单和适用拓扑见 `../AGENTS.md` §5–§6。

## 目录

| 文件 | 作用 |
|---|---|
| `otikm.c` / `otikm_core.c` | 守护进程 / 交接状态机 |
| `otilink.c` / `otitrans.c` | 设备层（SG_IO）/ 传输层（授权门控与收发） |
| `otiproto.c` / `otihid.c` | 线缆消息协议 / HID 报告构造 |
| `otiinput.c` / `oticlip.c` / `otixfer.c` | evdev 抓取与注入 / 剪贴板 / 大文件传输 |
| `otix11.c` / `keymod-guard.py` | X 访问封装（含错误处理）/ 卡键看护 |
| `*.sh` | 部署、启动与真机/本机回归脚本（注册规则见 `../AGENTS.md` §6） |
| `../windows/` | Windows 侧代理、部署与探针 |
| `../tools/` | 统一门禁 `gate.sh`、静态门禁 `doccheck.sh`、门禁自测 `test-gate.sh`、已知问题表 |
