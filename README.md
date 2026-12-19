# SCYROX 电量（ScyroxBattery）

一个原生 macOS 菜单栏小应用：无需打开浏览器里的 SCYROX S-center（https://gaming.scyrox.net ），直接通过 IOKit / IOHIDManager 与 SCYROX 无线接收器的厂商 HID 接口通信，实时读取鼠标电量与充电/连接状态，并常驻菜单栏。

没有第三方依赖，纯 Swift + AppKit + SwiftUI，直接编译成 `.app`。

## 功能

- **菜单栏实时显示电量**：自绘鼠标形状模板图标（机身液位随电量上升，自动适配浅色/深色菜单栏）+ 百分比（如 `76%`）；确定充电时在鼠标旁显示实心闪电；鼠标未连接或接收器未插入时图标与文字变暗并显示 `—`。
- **点击状态项弹出面板**（原生材质 + 自适应浅色/深色外观，图标同款近黑 + 酸橙绿主视觉）：
  - 顶部主卡片：自绘矢量鼠标图标（俯视轮廓、滚轮与按键分割线，机身液位高度表示电量百分比；充电实心闪电 / 推测空心闪电）、圆角大号电量百分比与状态胶囊（已连接 / 充电中 / 鼠标未连接）
  - 分组信息卡片（状态 / 设备信息）：电池电量、充电状态、USB 供电状态
  - 鼠标连接状态、接收器连接状态
  - 上次更新时间（HH:mm:ss）
  - 鼠标设备 VID:PID、接收器序列号
  - **刷新** 按钮（`⌘R`）、**退出** 按钮（`⌘Q`）
  - **开机自动启动** 开关（`SMAppService`，macOS 13+）
- **实时更新**：
  - 监听接收器输入报告（Report ID 8）中的电池通知（命令 `0x0E`）、USB 供电/充电通知（`0x20`）、无线连接状态通知（`0x2A`）。
  - 每 30 秒轮询一次设备卡片命令（命令 `46` / `0x2E`，十六进制报文首字节 `0x08` 后跟 `0x2E`）作为兜底；打开面板时也会立即刷新。
- **底座充电推测（启发式）**：鼠标放在接收器充电座上时会关闭 2.4G 无线链路，协议里没有任何实时充电字段。App 会在「接收器在线 + 鼠标无线断开 + 上次已知电量在 0–99%」时显示明确的推测状态「可能正在充电（推测）」：
  - 面板顶部保留上次电量百分比（标注「上次电量」「60%（上次）」），鼠标机身使用暗色酸橙液位填充、虚线描边空心闪电和虚线边框「推测」胶囊；充电状态行显示「可能正在充电（推测）」，悬停有原因提示（含上次读数的记录时间）。
  - 菜单栏保留百分比（字色变暗）并显示空心闪电（区别于真实充电的实心闪电）；提示为「可能正在充电（推测…）」。
  - 真实充电信号（卡片 `byte[5] == 1` 或通知 `0x20`）始终优先，显示确定的「充电中」；没有上次电量（首次启动且从未读到过电量）时维持「鼠标未连接」/`—`；鼠标重连、真实充电或接收器拔出会立即清除推测状态。
  - **上次电量持久化**：每次从设备读到有效电量（0–100%，卡片应答或 `0x0E` 通知，均在常规校验之后）都会把数值与读取时间写入 `UserDefaults`（`dev.scyroxbattery.menubar` 的 `lastKnownBattery` / `lastKnownBatteryAt`）。App 启动或重新打开接收器时先恢复该记录，因此「鼠标已放在底座上时重启 App」也能立即显示推测状态。超过 24 小时的记录在加载时忽略（避免展示一天前的旧百分比）；恢复的读数始终标注为「上次」并显示记录时间。接收器拔出/唤醒重置不会清除已持久化的历史记录（`lastKnownBattery` 键保持不变），新读数会覆盖旧值。
  - **上次 100% 的安静状态**：接收器在线、鼠标无线断开且上次电量为 100% 时不显示「可能正在充电（推测）」推测（没有可充的电量），但也不会退回「鼠标未连接 / `—`」，而是显示安静的「可能已充满（推测）」胶囊与「上次电量 100%（上次）」，鼠标图标显示满电但无闪电；真实充电信号（「充电中」）仍然照常优先。
- **设备热插拔/睡眠唤醒**：通过 `IOHIDManager` 匹配/移除回调感知接收器拔出与重新插入；监听 `NSWorkspace.didWakeNotification`，唤醒后重新枚举并打开接收器；请求连续超时也会自动重新打开 HID 接口。
- 仅发送只读的"读取设备卡片"命令，**不写入任何配置、不改固件**。

## 协议要点（来自 S-center 前端 `protocol.js` / `app.js`，并在真机验证）

- 报文固定 64 字节：

  | 偏移 | 含义 |
  | --- | --- |
  | 0 | Report ID，固定 `0x08` |
  | 1 | 命令 / 操作码 |
  | 2 | index |
  | 3 | payload 长度 |
  | 4..61 | payload（最多 58 字节） |
  | 62 | 设备状态（应答中 `0` 表示成功） |
  | 63 | 校验和 = `sum(bytes[0..<63]) & 0xFF` |

- 请求设备卡片：`08 2E 00 00 00 ... 36`（命令 `46`，校验和 `0x36`）。
- 卡片应答解析（与 S-center `rt()` 一致）：
  - `byte[4]` = 电量百分比
  - `byte[5] == 1` = USB 供电 / 充电中
  - `byte[6] == 1` = 鼠标已连接
  - `byte[12..13]` / `byte[14..15]` = 小端 VID / PID
  - `byte[16..28]` = 鼠标序列号（ASCII）
- 主动通知（校验和有效时解析）：
  - `byte[1] == 14`：`byte[4]` = 电量
  - `byte[1] == 32`：`byte[4] == 1` 表示 USB 供电 / 充电中
  - `byte[1] == 42`：`byte[62] == 0` 且 `byte[4]` 为 0/1，表示无线连接断开/连接
- 充电语义与 S-center `app.js` 完全一致：`rt()` 中 `usbPower: e[5] === 1, charging: e[5] === 1`，通知 `0x20`（32）中 `r[4] === 1`；是严格等于 1 而不是位掩码。
- **底座充电（实测，2026-12-19）**：V12L Ultra 的鼠标放在接收器底座上充电时，会关闭 2.4G 无线链路——接收器只上报 `0x2A`（`byte[4] == 0`，无线断开），随后命令 46 返回全 0 卡片（`08 2E 00 00 00 ... 36`），命令 45 无应答，也**不会**发出 `0x20` USB 供电/充电通知。此时充电状态在 HID 协议里不存在（S-center 同样丢失全部状态）。鼠标离开底座后 `0x2A` 恢复 `byte[4] == 1`，电量从 50% 升到 55%（确认底座确实在充电）；刚唤醒的约 0.3 秒内鼠标会先报一次 `0x63`(99)，随后恢复真实电量，属于鼠标电量计的瞬态值，不能当作实时的"充电中"信号。
- macOS IOKit 注意事项：
  - 输入报告回调的 buffer 首字节就是 Report ID（即 64 字节完整报文）。
  - `IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 8, fullPacket, 64)` 需要传入包含 Report ID 首字节的完整 64 字节（实测传 63 字节不含 ID 不会收到应答）。
  - V12L Ultra 接收器的厂商接口在 IOKit 里主 UsagePage 为 `0x0C`（Consumer）/ Usage `1`，报告端点 64 字节；按 `kIOHIDPrimaryUsagePageKey`（`0x0C` 或 `0xFF00`）+ 厂商 ID（`0x395A` / `0x2FE3`）匹配后，`IOHIDManagerOpen` 返回成功，无需额外权限（不会去打开键盘/鼠标接口）。读取该接口不需要输入监控或辅助功能权限。

## 构建

要求：macOS 13+、Xcode Command Line Tools（`swiftc`）。脚本按当前主机架构编译（Apple Silicon 为 arm64）。

```bash
./build.sh
```

产物：`build/ScyroxBattery.app`（ad-hoc 签名）。`build.sh` 会先清理并重新生成 `.app`，然后执行 `codesign --force --sign -`。

运行协议解析自测（不需要连接设备）：

```bash
./test.sh
```

## 安装与运行

```bash
# 方式一：直接在仓库里运行
open build/ScyroxBattery.app

# 方式二：安装到"应用程序"
cp -R build/ScyroxBattery.app /Applications/
open /Applications/ScyroxBattery.app
```

- 应用是纯菜单栏应用（`LSUIElement = true`），不会出现在 Dock 中。
- 菜单栏点击鼠标图标弹出面板；面板内可点"刷新"或"退出"。
- 首次运行 macOS 可能会询问是否允许应用从"下载"位置运行；本地构建的 ad-hoc 签名应用通常无提示。

### 开机自动启动

在面板底部打开"开机自动启动"。它会调用 `SMAppService.mainApp.register()`。建议先把应用放到 `/Applications` 再开启；如果系统提示需要批准，到 **系统设置 → 通用 → 登录项** 中允许。设置失败时面板会显示具体错误信息。

### 本机注意：Ice 菜单栏管理器

本机当前运行了 **Ice**（`/Applications/Ice.app`，`com.jordanbaird.Ice`），配置为 `ShowIceIcon = 0`、`ShowOnClick = 1`，新出现的第三方状态栏项目会被 Ice 自动收进"隐藏区域"（窗口被移动到屏幕左侧外）。因此首次启动后可能看不到 `SCYROX 电量`：

- 在菜单栏空白处按住 **Option 点击**（Ice 的 "Show hidden items" 交互），找到 `SCYROX 电量` 并把它拖到可见区域；或在 Ice 设置里的 "Menu Bar Layout" 将 `SCYROX 电量` 从 Hidden 拖到 Visible。
- 或者临时退出 Ice 即可看到所有状态栏项目。

这是 Ice 对新状态项的管理行为，不是应用本身未启动。

## 开发/调试辅助

- 调试日志：以环境变量启动二进制可把 TX/RX 十六进制报文写到 stderr：

  ```bash
  SCYROX_BATTERY_DEBUG=1 ./build/ScyroxBattery.app/Contents/MacOS/ScyroxBattery
  ```

- `kill -USR1 <pid>`：切换弹出面板（便于脚本/截图，不依赖鼠标点击）。
- `kill -USR2 <pid>`：把当前运行中的应用自身窗口渲染成 PNG，并写出 `state.json` 到 `/tmp/scyrox_battery_snapshot/`（可用环境变量 `SCYROX_BATTERY_SNAPSHOT_DIR` 改目录）。包含 `status-item.png`、`popover-content.png` 及通过 WindowServer 捕获自身窗口的 `capture-status-item.png`、`capture-popover.png`。
- `SCYROX_BATTERY_APPEARANCE=light|dark`：强制应用浅色/深色外观，便于分别截图验证。
- `SCYROX_BATTERY_DEMO_STATE=connected|charging|docked|disconnected|low|refreshing|receiver-off`：不依赖真实鼠标，按指定状态渲染面板（`connected` 为 76% 已连接，`docked` / `inferred` 为底座充电推测状态，仅用于预览截图）。

## 截图证据

- `screenshots/popover-v4.png` / `popover-v4-dark.png`：鼠标形状矢量主视觉（俯视鼠标轮廓 + 滚轮/按键细节，机身液位 = 电量）的已连接 76% 状态（浅色 / 深色，WindowServer 自捕获真实窗口）。
- `screenshots/popover-v4-charging.png`：确定充电（68%，绿色液位 + 实心闪电）演示状态。
- `screenshots/popover-v4-docked.png` / `popover-v4-docked-dark.png`：底座充电推测状态（60%，暗色酸橙液位 + 空心闪电 + 虚线光环与「推测」胶囊）。
- `screenshots/popover-v4-disconnected.png`：鼠标未连接状态（变暗空心鼠标轮廓，百分比 `—`）。
- `screenshots/popover-v4-low.png`：低电量（12%，橙红液位告警）。
- `screenshots/menubar-v4.png`：新菜单栏状态项的浅色 / 深色合成预览（已连接 76%、充电中 68%、推测充电 60%、未连接 —；像素来自运行中 App 自捕获的状态项按钮）。
- `screenshots/menubar-v4-1x-2x.png`：菜单栏模板图标 1× / 2× 渲染检查（含 1× 最近邻放大 4× 的像素视图，确认 16–18pt 下仍清晰可辨）。
- `screenshots/menubar-crop.png`：旧版菜单栏状态项 `🔋 45%` + 展开面板（保留作对比，从下方 `screenshot.png` 裁切）。
- `screenshots/screenshot.png`：按状态项与弹窗的真实屏幕坐标合成的全屏截图。
- `screenshots/popover-v2.png` / `popover-v2-dark.png`：重新设计后的面板（浅色 / 深色，366×516，WindowServer 自捕获真实窗口）。
- `screenshots/popover-v2-charging.png` / `popover-v2-disconnected.png`：充电中与鼠标未连接状态预览（演示状态渲染）。
- `screenshots/popover-v3-docked.png` / `popover-v3-docked-dark.png`：底座充电推测状态（浅色 / 深色，`SCYROX_BATTERY_DEMO_STATE=docked` 演示状态自捕获）。
- `screenshots/status-item-docked.png`：底座充电推测状态的菜单栏状态项（`60%` + 空心闪电 + 变暗字色，自捕获）。
- `screenshots/popover-v3-docked-live.png`：真机实测截图（2026-12-19 16:57）：鼠标离线后放回充电座，App 记录到上次电量 70%，显示「可能正在充电（推测）」。
- `screenshots/popover-v5-restart-docked.png`：真机实测（2026-12-19 19:24，鼠标在充电座上、接收器返回全 0 卡片）：重启 App 后从持久化记录恢复并显示「可能正在充电（推测）」与「70%（上次）」。**注意**：该截图中持久化的 `lastKnownBattery=70` 是按协调者批准的兜底方案写入的种子测试值（70% 来自 16:57 真机曾观测到的读数；`lastKnownBatteryAt` 为测试时刻），仅用于验证重启恢复链路；验证后已恢复真机实际持久化的 100% 记录。菜单栏状态项见 `screenshots/menubar-v5-restart-docked.png`。
- `screenshots/popover-v5-restart-docked-full.png` / `screenshots/menubar-v5-restart-docked-full.png`：真机实测（2026-12-19 19:24，鼠标在充电座上）：重启 App 后从真机实际持久化的 100% 记录恢复，显示安静的「可能已充满（推测）」与「100%（上次）」，菜单栏显示 `100%`（满电鼠标图标、无闪电）。
- `screenshots/popover.png`：旧版面板截图（保留作对比，672×788，含箭头与圆角）。
- `screenshots/status-item.png`：运行中的 App 捕获的菜单栏状态项按钮（146×48，@2x）。

> 说明：当前工作 shell 的父进程（Orca Agents）没有"屏幕录制"TCC 权限，系统 `screencapture` 只能拿到桌面壁纸与左侧应用菜单，拿不到其他应用窗口和状态栏项目（Orca Computer Use 的截图也因同一原因失败）。因此 `screenshot.png` 的菜单栏空白区域来自系统 `screencapture`，而状态项和弹窗像素来自运行中的 App 自身通过 WindowServer 捕获的真实窗口（`capture-status-item.png` / `capture-popover.png`），再按 App 报告的真实坐标贴回屏幕截图。原始窗口捕获图也已一并保存。

## 实测记录（本机，2026-12-19）

- 环境：macOS 15.7.3 (24G419)，Apple M3 Max，显示器 3840×2160@2x。
- 设备：`V12L Ultra RECEIVER`，VID `0x395A`，PID `0x0008`，版本 `0.18`，序列号 `AA26110217193`。
- 首次读取设备卡片（16:08 北京时间）：电量 **45%**，`usbPower=false`、`charging=false`，`connected=true`，鼠标卡片 VID/PID 为 `0x395A:0x0009`（接收器 PID 是 8，卡片里的鼠标 PID 为 9，按原样展示），序列号 `AA26110217193`。
- 原始应答：

  ```text
  08 2E 00 00 2D 00 01 18 00 18 00 0A 5A 39 09 00 41 41 32 36 31 31 30 32 31 37 31 39 33 55 00 ... 00 42
  ```

- 约 1 分钟后（鼠标静置进入省电/休眠），接收器卡片应答变为全 0（`connected=0`），App 正确切换为变暗的 `—` 与"鼠标未连接"状态；接收器本身仍保持连接。鼠标移动唤醒后，卡片会恢复 `connected=1`，通知 `0x2A` 或 30 秒轮询会刷新电量。
- 轮询：带调试日志运行 33 秒，观测到 t=0 与 t=30s 两次 `TX card request` 均收到有效应答。
- 底座充电实测（16:42 左右，鼠标在接收器上充电期间）：底座充电期间接收器只发送无线断开通知 `0x2A`（byte4=0）并让命令 46 返回全 0 卡片，没有任何充电/USB 供电字段可读；离开底座时 `0x2A` byte4=1，通知 `0x0E` 与卡片电量从 50% 升到 55%，随后放到桌面上约 20 秒后（回到底座）又收到 `0x2A` byte4=0。官方 S-center 在底座充电时同样显示不到设备状态。因此"底座上充电"无法通过 HID 实时读出，**只有鼠标经 USB 线充电时**才会出现 `byte[5] == 1` / `0x20` 通知（这也是 S-center 的"充电中"来源）。
- 未验证项：
  - 有线 USB 充电（USB 线接鼠标或接收器）下的 `byte[5] == 1` / `0x20` 通知未在真机触发（仅由网站代码与合成报文单测覆盖）；
  - 接收器物理拔出/重插与系统睡眠/唤醒未实际执行，对应代码路径已实现（`IOHIDManager` 匹配/移除回调、`didWakeNotification`、超时重开、扫描 `IOHIDManagerCopyDevices`）；
  - 主动通知 `0x0E`/`0x2A` 已在真机捕获并纳入 `./test.sh` 真实报文单测（`0x20` 仍只用合成报文覆盖）。
  - 对照实验：鼠标离开底座后在桌面静置、不移动约 2 分 38 秒（App 每 30 秒轮询一次 card），期间卡片始终保持 `connected=1`、电量 60%，没有收到 `0x2A` 断开通知，也未复现之前"约 1 分钟自动休眠变全 0"（轮询可能让鼠标保持唤醒；休眠设置读取为 60000ms）。因此运行中收到的 `0x2A` 断开通知目前只在放上底座时观测到；但理论上关机/超出范围也可能产生同样的 `0x2A`，所以 App 只把它作为「可能正在充电（推测）」的启发式状态，并在文案、图标和提示里明确标注为推测；真实充电信号、100% 满电、无上次电量、鼠标重连或接收器拔出都会被排除/清除。
  - 真机验证（16:57）：运行中的 `/Applications/ScyroxBattery.app` 在鼠标短暂离开底座再放回后，`state.json` 显示 `mouseConnected=false`、`inferredDockCharging=true`、`lastKnownBattery=70`、`displayBattery=70`、`statusItemTitle="70%"`，面板显示「可能正在充电（推测）」与「70%（上次）」，见 `screenshots/popover-v3-docked-live.png`。
  - 真机验证（19:24，重启恢复）：鼠标在充电座上（接收器卡片为全 0，`mouseConnected=false`）时重启 `/Applications/ScyroxBattery.app`。真机在 19:21 连接时曾写入 `lastKnownBattery=100`、`lastKnownBatteryAt=2026-12-19T11:22:17Z`；重启后 `state.json` 显示 `receiverConnected=true`、`mouseConnected=false`、`inferredDockCharging=false`、`hasLastKnownFullBattery=true`、`lastKnownBattery=100`、`displayBattery=100`、`isShowingLastKnownBattery=true`、`statusItemTitle="100%"`，面板显示「可能已充满（推测）」与「100%（上次）」，见 `screenshots/popover-v5-restart-docked-full.png`。
  - 真机验证（19:24，<100% 重启恢复，种子测试值）：将 `UserDefaults` 临时改为协调者批准的种子值（`lastKnownBattery=70`，取自 16:57 真机实际观测；`lastKnownBatteryAt` 为测试时刻）后在鼠标仍位于充电座时重启 App，日志显示 `restored lastKnownBattery=70`，`state.json` 显示 `receiverConnected=true`、`mouseConnected=false`、`inferredDockCharging=true`、`lastKnownBattery=70`、`displayBattery=70`、`isShowingLastKnownBattery=true`、`statusItemTitle="70%"`，面板显示「可能正在充电（推测）」与「70%（上次）」，见 `screenshots/popover-v5-restart-docked.png`。验证后已恢复真机实际持久化的 100% 记录并正常重启，安装的 App 中没有残留种子值。
  - 持久化实测（19:21）：新版本运行且鼠标在线 100% 时，`defaults read dev.scyroxbattery.menubar` 可见 `lastKnownBattery = 100` 与 `lastKnownBatteryAt`；每次 30 秒轮询到有效读数都会刷新读取时间。`<100` 时鼠标唤醒瞬态 `0x0E`(99) 仍会按原逻辑被当作读数（与单测一致），未新增特殊过滤。
- 其他 SCYROX 型号共用同一套 S-center 协议（`protocol.js` 中 VID `0x395A` / `0x2FE3`，PID 奇数为鼠标、偶数为接收器），但本应用只在 V12L Ultra 接收器（`0x0008`）上实测过；其他型号的厂商接口 UsagePage 或报告格式若有差异，可能需要调整匹配条件。
- 面板中"鼠标设备"显示 `0x395A:0x0009` 是设备卡片原样返回的值，和 products.js 里 V12L Ultra 的 `mousePid: 7` 不一致（可能是本机固件/配对上报差异），不影响电量读取。

## 文件结构

```text
Sources/
  main.swift              应用入口（NSApplication, accessory）
  AppDelegate.swift       状态栏项、弹窗、调试信号/自捕获
  AppModel.swift          SwiftUI ObservableObject、开机自启动（SMAppService）
  PopoverView.swift       弹出面板界面（含主卡片鼠标液位图标）
  MenuBarIcon.swift       菜单栏鼠标形状模板图标（矢量绘制，填充=电量，充电闪电）
  MouseGlyphGeometry.swift 鼠标轮廓/滚轮/闪电矢量路径（面板与菜单栏共用）
  HIDController.swift     IOHIDManager/IOHIDDevice 枚举、打开、轮询、通知、唤醒/重插
  DeviceState.swift       状态模型、上次电量持久化（BatteryHistoryStore）与状态行电池图标映射
  Protocol.swift          64 字节报文构造/校验/解析
Tests/main.swift       协议解析单元检查
Resources/Info.plist   应用 Info.plist（LSUIElement）
build.sh               构建 + ad-hoc 签名 -> build/ScyroxBattery.app
test.sh                运行协议解析测试
screenshots/           验证截图
README.md              本文件
```
