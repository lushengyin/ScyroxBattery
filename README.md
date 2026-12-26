# SCYROX 电量（ScyroxBattery）

一个原生 macOS 菜单栏小应用：无需打开浏览器里的 SCYROX S-center（https://gaming.scyrox.net ），直接通过 IOKit / IOHIDManager 与 SCYROX 无线接收器的厂商 HID 接口通信，实时读取鼠标电量与充电/连接状态，并常驻菜单栏。

没有第三方依赖，纯 Swift + AppKit + SwiftUI，直接编译成 `.app`。

- 当前版本：`v1.1.0`
- 下载安装包：[Releases](https://github.com/lushengyin/ScyroxBattery/releases/latest)（`ScyroxBattery-1.1.0.dmg`，约 1.5 MB）
- 状态截图：[见下方「状态截图」](#状态截图)

## 功能

- **菜单栏实时显示电量**：自绘鼠标形状模板图标（机身液位随电量上升，自动适配浅色/深色菜单栏）+ 百分比（如 `76%`）；确定充电时在鼠标旁显示实心闪电；鼠标未连接或接收器未插入时图标与文字变暗并显示 `—`。
- **点击状态项弹出面板**（原生材质 + 自适应浅色/深色外观，图标同款近黑 + 酸橙绿主视觉）：
  - 顶部主卡片：自绘矢量鼠标图标（俯视轮廓、滚轮与按键分割线，机身液位高度表示电量百分比；充电实心闪电 / 推测空心闪电）、圆角大号电量百分比与状态胶囊（已连接 / 充电中 / 可能正在充电（推测） / 可能已充满（推测） / 鼠标未连接 / 接收器未连接）
  - 分组信息卡片（状态 / 充电与续航 / 设备信息）：电池电量、充电状态、USB 供电状态；上次充电时间、上次充电时长、已使用时长、电量变化（如 `100% → 76%`）、满电续航估算；鼠标连接状态、接收器连接状态
  - **充电与续航**：记录每次充电的开始/结束时间、充电前后电量与来源（真实充电信号 / 经电量上升确认的底座充电），在面板中显示「上次充电（今天 18:30 / 昨天 18:30 / 日期）」、已使用时长、电量变化与标注为「估算」的满电续航；确定性充电中改为显示「充电中…」、开始充电时间、已充时长与充电方式；没有记录时显示「暂无记录」
  - 上次更新时间（HH:mm:ss）
  - 鼠标设备 VID:PID、接收器序列号
  - **刷新** 按钮（`⌘R`）、**退出** 按钮（`⌘Q`）
  - **开机自动启动** 开关（`SMAppService`，macOS 13+）
- **实时更新**：
  - 监听接收器输入报告（Report ID 8）中的电池通知（命令 `0x0E`）、USB 供电/充电通知（命令 `0x20`）、无线连接状态通知（命令 `0x2A`）。
  - 常规每 30 秒轮询一次设备卡片命令（命令 `46` / `0x2E`，十六进制报文首字节 `0x08` 后跟 `0x2E`）作为兜底；**鼠标离线（底座充电/休眠）或正在充电时每 5 秒快速轮询一次**，并在收到 `0x2A` 重连通知时立即读取卡片，让唤醒/离开底座后的电量尽快刷新；打开面板时也会立即刷新。
- **底座充电推测（启发式）**：鼠标放在接收器充电座上时会关闭 2.4G 无线链路，协议里没有任何实时充电字段。App 会在「接收器在线 + 鼠标无线断开 + 上次已知电量在 0–99%」时显示明确的推测状态「可能正在充电（推测）」：
  - 面板顶部保留上次电量百分比（标注「上次电量」「60%（上次）」），鼠标机身使用暗色酸橙液位填充、虚线描边空心闪电和虚线边框「推测」胶囊；充电状态行显示「可能正在充电（推测）」，悬停有原因提示（含上次读数的记录时间）。
  - 菜单栏保留百分比（字色变暗）并显示空心闪电（区别于真实充电的实心闪电）；提示为「可能正在充电（推测…）」。
  - 真实充电信号（卡片 `byte[5] == 1` 或通知 `0x20`）始终优先，显示确定的「充电中」；没有上次电量（首次启动且从未读到过电量）时维持「鼠标未连接」/`—`；鼠标重连、真实充电或接收器拔出会立即清除推测状态。
  - **上次电量持久化**：每次从设备读到有效电量（0–100%，卡片应答或 `0x0E` 通知，均在常规校验之后）都会把数值与读取时间写入 `UserDefaults`（`dev.scyroxbattery.menubar` 的 `lastKnownBattery` / `lastKnownBatteryAt`）。App 启动或重新打开接收器时先恢复该记录，因此「鼠标已放在底座上时重启 App」也能立即显示推测状态。超过 24 小时的记录在加载时忽略（避免展示一天前的旧百分比）；恢复的读数始终标注为「上次」并显示记录时间。接收器拔出/唤醒重置不会清除已持久化的历史记录（`lastKnownBattery` 键保持不变），新读数会覆盖旧值。
  - **上次 100% 的安静状态**：接收器在线、鼠标无线断开且上次电量为 100% 时不显示「可能正在充电（推测）」推测（没有可充的电量），但也不会退回「鼠标未连接 / `—`」，而是显示安静的「可能已充满（推测）」胶囊与「上次电量 100%（上次）」，鼠标图标显示满电但无闪电；真实充电信号（「充电中」）仍然照常优先。满电待机只是界面推测，不会开始或累计充电会话。
- **充电记录与续航估算**：
  - **充电会话判定**：只有真实充电信号（卡片 `byte[5] == 1` 或通知 `0x20`）才直接开始并累计充电会话；真实信号关闭、接收器断开时结束。由于鼠标休眠/闲置也会断开无线链路，与放在底座上在协议里无法区分，**无线断开不再直接记为充电会话**：这段离线时间只作为「待确认的底座推断」跟踪并单独持久化（`chargePendingInference` 键），鼠标重新连接后只有观察到电量确实上升（后一次读数高于断开前读数）且时长合理（≤ 12 小时）时，才补记为一次已完成的底座充电会话；电量持平/下降（休眠耗电）、缺少断开前读数、或离线超过 12 小时都会直接丢弃，不写入历史。若收到过明确的 `0x2A` 无线断开事件，推断的充电开始时间会以该事件时刻为准，避免把之前的桌面闲置时间算进充电时长。满电待机（100%）不计入充电记录。因此休眠、闲置、断开、无数据间隔都不会累计为充电时长，也不会把「上次充电」刷新到昨天。
  - **记录内容**：开始时间、结束时间、充电前电量（未知则留空）、充电结束后的首个有效电量读数（自动忽略唤醒后约 0.5 秒内出现的瞬态 `99%` / `0x63`，除非它持续超过这个窗口）、以及本次是真实信号还是推测（`isDefinitive`）。结束后的读数在鼠标首次在线时补录，若当时未联网则保持未知并在下次有效读数出现时补全。
  - **持久化与恢复**：最近 10 次会话（JSON）写入 `UserDefaults`（`dev.scyroxbattery.menubar` 的 `chargeSessions` 键），未确认的底座推断另行写入 `chargePendingInference` 键（退出 App 时记录最后观测时间），时间均为 `Date`。加载时会清洗异常历史：未确认的推断会话、电量没有上升的休眠伪会话、开放状态的推断会话、超过 12 小时的离谱会话都会被丢弃。App 重启时若确定性充电仍在进行，短时间离线（≤ 2 分钟）会沿用原会话继续计时；若离线间隔更长（系统睡眠、退出 App、HID 无数据），旧会话以最后一次观测到的时间结束，恢复观测后另起新会话，静默间隔不计入充电时长；若重启后发现已不在充电，则以最后一次观测到充电的时间（`lastSeenAt`）作为结束时间并补录当前电量。底座推断在重启后若鼠标仍在底座上会沿用原开始时间继续等待电量确认；若重启时鼠标已离开，则只按退出前最后观测到的底座时刻计算已确认时长，不把退出期间的空档算进去。快速反复放上/离开底座或通知抖动在 5 秒内会合并为同一次会话（防抖）；重启/唤醒时的中间状态不会误产生会话。
  - **面板展示**：非充电状态显示「上次充电」相对时间（悬停显示本地绝对时间、充电时段、来源与平均充电速度）、「充电时长」（如 `18:30–18:52，共 22 分钟`）、「已使用」（每分钟刷新/定时刷新）、「电量变化」与「续航估算」。电量变化在充后尚未掉电时显示本次充电的前后变化（如 `15% → 55%`），电量下降后显示「充后 → 当前」（如 `55% → 48%`，满电充后无掉电时显示 `12% → 100%`），无实时电量时显示「充后 55%」；悬停同时给出「充电前 15% → 充后 55%，当前 55%」。续航估算按 `已使用时长 × 100 ÷ 电量下降百分比` 线性计算满电等效可用时间，明确标注「（估算）」；已使用不足 5 分钟、电量未下降至少 1%、缺少充后/当前电量或距上次充电超过 14 天时显示「数据不足」，悬停说明原因。确定性充电会切换到「本次充电 充电中…」；底座推断处于待确认阶段时会显示「本次充电 可能正在充电…」（标注「底座充电（推测，待确认）」，开始充电时间与已充时长实时刷新），鼠标唤醒并确认电量上升后才写入历史。
  - **注意**：「可能正在充电（推测）」仍是界面层面的启发式提示（接收器在线 + 无线断开 + 上次电量 <100%），但只有重新连接后电量确实上升的离线区间才会成为充电记录；鼠标在桌面上休眠/闲置导致的无线断开会被识别为未充电并丢弃。系统即将睡眠时会把进行中的充电会话固定在睡眠时刻并清除未确认的底座推断，唤醒后的睡眠间隔不计入充电时长。
  - **底座充电期间的实时电量限制**：V12L Ultra 放在接收器底座上充电时会关闭 2.4G 无线链路，接收器对设备卡片命令（`0x2E`）只返回全 0 空白卡片，也不会发送 `0x0E` 电量通知；协议中没有可查询底座充电电量/充电状态的命令（对照 S-center 前端只使用 `0x2E`/`0x2D`/`0x18`/`0x21` 及配置读写命令，且其说明写明“网页只监听设备主动上报，不定时查询”）。因此**鼠标留在底座期间无法读取真实电量**：App 会每 5 秒轮询并在 `0x2A` 重连时立即刷新，同时显示上次已知电量（标注「上次」）、推断的开始充电时间与已充时长；鼠标一离开底座/被唤醒就立即读取最新电量，确认本次充电记录，并据此更新电量变化、充电速度与续航估算。若充满后仍长时间留在底座，推断的结束时间只能是鼠标重新连接的时刻（充电时长可能偏长）。
- **设备热插拔/睡眠唤醒**：通过 `IOHIDManager` 匹配/移除回调感知接收器拔出与重新插入；监听 `NSWorkspace.willSleepNotification`（冻结进行中的充电会话时刻）与 `NSWorkspace.didWakeNotification`（唤醒后重新枚举并打开接收器）；请求连续超时也会自动重新打开 HID 接口。
- 仅发送只读的"读取设备卡片"命令，**不写入任何配置、不改固件**。

## 安装（从 Releases 下载 DMG）

系统要求：macOS 13 及以上。当前 Release 的 DMG 为 **Apple Silicon（arm64）** 构建；Intel Mac 可按下方「构建」从源码编译（`build.sh` 按本机架构编译）。

1. 打开 [Releases 页面](https://github.com/lushengyin/ScyroxBattery/releases/latest)，下载最新的 `ScyroxBattery-<版本>.dmg`（当前为 `ScyroxBattery-1.1.0.dmg`）。
2. 双击挂载 DMG，把 `ScyroxBattery.app` 拖到 `Applications` 文件夹（DMG 内含 `Applications` 快捷方式）。
3. 从「应用程序」启动，菜单栏会出现 SCYROX 鼠标电量状态项。

校验下载的安装包（可选）：

```bash
# 在同一目录下载 .dmg 和 .dmg.sha256 后执行
shasum -a 256 -c ScyroxBattery-1.1.0.dmg.sha256
```

> **关于 Gatekeeper**：应用使用 ad-hoc 签名，未经过 Apple 公证。通过浏览器下载后首次打开可能被系统拦截（提示"无法验证开发者"或"已损坏，应移到废纸篓"）。可右键点击 `ScyroxBattery.app` →「打开」，或在「系统设置 → 隐私与安全性」中点击「仍要打开」；也可以用命令移除隔离属性：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/ScyroxBattery.app
> ```

## 状态截图

以下截图均来自 App 自身窗口/状态项的自捕获（或从自捕获图裁切到窗口/状态项本身），**不包含桌面、壁纸、程序坞、其他窗口或无关的菜单栏项目**。各状态通过演示钩子 `SCYROX_BATTERY_DEMO_STATE=...` 渲染，其中充电与续航卡片里的时间/电量为演示钩子注入的确定性演示记录（不写入真实 `chargeSessions` 持久化），已在图注中注明。

### 已连接（未充电）

![已连接（未充电）：76%](docs/screenshots/state-connected.png)

菜单栏显示 `76%` + 鼠标液位图标；面板顶部为「已连接 · 未充电」，设备信息显示 VID:PID 与接收器序列号；「充电与续航」显示上次充电时间、充电时长、已使用时长、电量变化 `100% → 76%` 与满电续航估算「约 22 小时 13 分（估算）」。

> 截图说明：演示钩子 `SCYROX_BATTERY_DEMO_STATE=connected` 渲染的 76% 已连接状态（本机真机未读到过 76%，真实读数记录见「实测记录」），并注入一条 5 小时 20 分前结束、充后 100% 的演示充电记录。

### 已连接 · 充电中（USB 供电，确定状态）

![已连接 · 充电中（USB 供电）：68%](docs/screenshots/state-charging-demo.png)

状态胶囊与充电状态行显示「充电中」，USB 供电为「已连接」；主视觉为绿色液位 + 实心闪电，菜单栏百分比旁显示实心闪电；「充电与续航」改为显示「本次充电 充电中…」（开始充电时间、已充时长、充电方式「USB 供电」）。该状态由真实充电信号（卡片应答 `byte[5] == 1` 或通知 `0x20`）驱动。

> 截图说明：演示钩子 `SCYROX_BATTERY_DEMO_STATE=charging` 渲染的 68% 状态，并注入一条 18 分钟前开始的演示充电中会话。本机只在接收器充电座上实测过无线充电（协议不上报充电字段）；有线 USB 充电的确定信号仅由协议代码与合成报文单测覆盖，尚未在真机触发，因此这里如实标注为演示状态截图。

### 离线在充电座：「可能正在充电（推测）」（<100%）

![可能正在充电（推测）：60%（上次）](docs/screenshots/state-dock-inferred.png)

鼠标在接收器充电座上（无线链路断开、接收器卡片全 0）时，接收器在线但鼠标无线未连接；面板显示「可能正在充电（推测）」与上次电量「60%（上次）」，主视觉为暗色酸橙液位、虚线空心闪电与虚线「推测」胶囊；「充电与续航」显示「本次充电 充电中…」、「开始充电」、「已充时长」与「充电方式：底座充电（推测）」。菜单栏保留 `60%`（字色变暗）+ 空心闪电。

> 截图说明：演示钩子 `SCYROX_BATTERY_DEMO_STATE=docked` 渲染的 60% 推测充电状态（含 25 分钟前开始的演示推测会话）。先前版本的真机 70% 重启恢复实测记录保留在「实测记录」中；本次因新增「充电与续航」卡片而重新自捕获截图。

### 离线在充电座：「可能已充满（推测）」（100% 上次）

![可能已充满（推测）：100%（上次）](docs/screenshots/state-dock-full.png)

鼠标在充电座上且上次读数为 100% 时，不显示「可能正在充电（推测）」，也不退回 `—`，而是显示安静的「可能已充满（推测）」与「100%（上次）」，主视觉为满电鼠标、无闪电。真实运行中满电待机只是界面推测，不会开始或累计充电会话；演示钩子 `SCYROX_BATTERY_DEMO_STATE=full` 为了展示充电卡片排版，会注入一条进行中的演示会话，因此截图中仍显示「本次充电 可能已充满…」与「充电方式：满电待机（推测）」。

> 截图说明：演示钩子 `SCYROX_BATTERY_DEMO_STATE=full` 渲染的 100% 满电待机状态（含 35 分钟前开始的演示会话）。先前的真机 19:24 重启恢复实测记录保留在「实测记录」中。

### 鼠标未连接（接收器在线）

![鼠标未连接：—](docs/screenshots/state-mouse-disconnected.png)

接收器已连接但鼠标无线未连接（且没有可用的上次电量记录）时，面板显示「鼠标未连接」、电量 `—`，鼠标轮廓变暗；状态行显示接收器「已连接」、鼠标连接「未连接」；「充电与续航」仍可显示历史记录（演示图为昨天结束的充电、已使用 22 小时 15 分、充后 100%，因无实时电量续航估算显示「数据不足」）。

> 截图说明：演示钩子 `SCYROX_BATTERY_DEMO_STATE=disconnected` 渲染，并注入一条昨天结束的演示充电记录以展示无实时电量时的排版。

### 接收器未连接

![接收器未连接：—](docs/screenshots/state-receiver-disconnected.png)

接收器被拔出或 HID 设备未打开时，面板状态胶囊显示「接收器未连接」，鼠标连接与接收器均显示「未连接」，电量 `—`；菜单栏图标变暗并显示 `—`；「充电与续航」在没有历史记录时显示「暂无记录」。

> 截图说明：演示钩子 `SCYROX_BATTERY_DEMO_STATE=receiver-off` 渲染的 App 内容自捕获（浅色）。

### 菜单栏状态项一览（浅色 / 深色）

![菜单栏状态项：已连接 76%、充电中 68%、推测充电 60%、未连接 —，浅色与深色](docs/screenshots/state-menubar.png)

四个菜单栏状态从左到右：已连接（`76%`，实心液位鼠标）、真实充电中（`68%` + 实心闪电）、底座充电推测（`60%` + 空心闪电、字色变暗）、未连接（`—`，图标变暗）。上下两行分别为浅色与深色菜单栏下的模板渲染效果。

> 截图说明：由运行中 App 自捕获的状态项按钮 PNG（`status-item.png`，透明背景）拼合而成，仅包含 SCYROX 自己的状态项与说明文字，不含其他菜单栏图标或桌面内容；数值为演示钩子状态。

### 其他状态：低电量（12%）

![低电量（12%）](docs/screenshots/state-low.png)

电量 ≤ 20% 时液位与电池图标切换为橙红告警色，状态胶囊与充电状态仍为「已连接 · 未充电」；「充电与续航」中的电量变化与图标随之变为低电量告警色（演示记录为 `100% → 12%`，估算约 10 小时 59 分）。

> 截图说明：演示钩子 `SCYROX_BATTERY_DEMO_STATE=low` 渲染，并注入一条 9 小时 40 分前结束的演示充电记录。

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
- **底座充电（实测，2026-12-19；2026-12-26 复核 S-center）**：V12L Ultra 的鼠标放在接收器底座上充电时，会关闭 2.4G 无线链路——接收器只上报 `0x2A`（`byte[4] == 0`，无线断开），随后命令 46 返回全 0 卡片（`08 2E 00 00 00 ... 36`），命令 45 无应答，也**不会**发出 `0x20` USB 供电/充电通知。此时充电状态在 HID 协议里不存在（S-center 同样丢失全部状态）。复核 S-center `app.js`（v1.0.61）：它只主动发送设备卡片 `0x2E`、序列号 `0x2D`、接收器版本 `0x18`/`0x21` 以及配置读写命令，没有查询电池/充电状态的命令；电量只来自 `0x2E` 卡片 `byte[4]` 和 `0x0E` 主动通知，底部提示也写明“网页只监听设备主动上报，不定时查询”。鼠标离开底座后 `0x2A` 恢复 `byte[4] == 1`，电量从 50% 升到 55%（确认底座确实在充电）；刚唤醒的约 0.3 秒内鼠标会先报一次 `0x63`(99)，随后恢复真实电量，属于鼠标电量计的瞬态值，不能当作实时的"充电中"信号。
- macOS IOKit 注意事项：
  - 输入报告回调的 buffer 首字节就是 Report ID（即 64 字节完整报文）。
  - `IOHIDDeviceSetReport(dev, kIOHIDReportTypeOutput, 8, fullPacket, 64)` 需要传入包含 Report ID 首字节的完整 64 字节（实测传 63 字节不含 ID 不会收到应答）。
  - V12L Ultra 接收器的厂商接口在 IOKit 里主 UsagePage 为 `0x0C`（Consumer）/ Usage `1`，报告端点 64 字节；按 `kIOHIDPrimaryUsagePageKey`（`0x0C` 或 `0xFF00`）+ 厂商 ID（`0x395A` / `0x2FE3`）匹配后，`IOHIDManagerOpen` 返回成功，无需额外权限（不会去打开键盘/鼠标接口）。读取该接口不需要输入监控或辅助功能权限。

## 构建与测试

要求：macOS 13+、Xcode Command Line Tools（`swiftc`）。脚本按当前主机架构编译（Apple Silicon 为 arm64）。

版本号由仓库根目录的 `VERSION` 文件统一管理（当前 `1.1.0`）。`build.sh` 读取它并写入 `Resources/Info.plist` 的 `CFBundleShortVersionString` 与 `CFBundleVersion`，再复制进 `.app`。

```bash
./build.sh        # -> build/ScyroxBattery.app（ad-hoc 签名，版本号来自 VERSION）
./test.sh         # 协议解析/状态机/持久化自测（不需要连接设备）
```

运行应用：

```bash
open build/ScyroxBattery.app
```

## 打包 DMG

```bash
./scripts/make-dmg.sh
```

脚本会：

1. 运行 `./build.sh`（如已构建可加 `--skip-build` 复用 `build/ScyroxBattery.app`，但会校验包内版本与 `VERSION` 一致）；
2. 在临时目录放入 `ScyroxBattery.app` 与指向 `/Applications` 的符号链接；
3. 用 `hdiutil create` 生成压缩 DMG：`dist/ScyroxBattery-<版本>.dmg`（卷名 `ScyroxBattery <版本>`）；
4. 自动挂载 DMG 校验：应用存在、`Applications` 链接有效、包内版本一致、`codesign --verify --deep --strict` 通过，然后卸载；
5. 生成并校验 `dist/ScyroxBattery-<版本>.dmg.sha256`。

`dist/` 与 `build/` 均在 `.gitignore` 中，不入库；分发以 GitHub Releases 上的 DMG 为准。

## 版本号与发布新版本

版本号只改一处：`./scripts/release.sh <版本号>`（或 `--bump`）会自动更新 `VERSION` 与 `Resources/Info.plist`，无需手动改两处。

**发版前必须先更新 [`CHANGELOG.md`](CHANGELOG.md)**：在文件顶部新增目标版本的小节，标题固定为 `## [<版本号>] - YYYY-MM-DD`（如 `## [1.2.0] - 2026-12-21`），下面用「新增 / 变更 / 修复」列出本次面向用户的更新内容。`scripts/release.sh` 会把该小节放到 GitHub Release 说明最开头的「更新内容」中；如果 `CHANGELOG.md` 缺少目标版本的小节（或内容为空），脚本会直接报错退出，不会发版。

**以后发新版本：先在 `CHANGELOG.md` 写好新版本小节并提交，再直接运行 `./scripts/release.sh <新版本号>`（或 `--bump patch|minor|major`）→ 自动跑测试/构建/打 tag/推送/发布 GitHub Release 并附 DMG。**

```bash
# 1. 编辑 CHANGELOG.md，顶部新增：
#    ## [1.2.0] - 2026-12-21
#    ### 新增
#    - ...
# 2. 预览生成好的 Release 说明（不测试/构建/打 tag/发布，允许工作区有未提交改动）
./scripts/release.sh 1.2.0 --dry-run

# 指定版本号（语义化版本 MAJOR.MINOR.PATCH）
./scripts/release.sh 1.1.0

# 或从当前 VERSION 自动递增
./scripts/release.sh --bump patch   # 1.0.0 -> 1.0.1
./scripts/release.sh --bump minor   # 1.0.0 -> 1.1.0
./scripts/release.sh --bump major   # 1.0.0 -> 2.0.0

# 附加 Release 说明（追加在「补充说明」小节，不会替换自动生成的更新内容/下载信息）/ 额外上传附件
./scripts/release.sh 1.1.0 --notes "修复了 ..."
./scripts/release.sh 1.1.0 --notes-file RELEASE_NOTES.md
./scripts/release.sh 1.1.0 --asset dist/source.zip
```

生成的 Release 说明结构：

1. `## 更新内容`：从 `CHANGELOG.md` 读取的目标版本小节正文（必填）；
2. `## ScyroxBattery v<版本>`：下载方式、系统要求、安装包体积、SHA256、校验命令与 README 链接；
3. `## 补充说明`：仅当传入 `--notes` / `--notes-file` 时追加；
4. 折叠在 `<details>` 中的提交记录（`git log --oneline <上一个 tag>..<本次 tag>`；首个版本列出全部提交）。

`scripts/release.sh` 的完整流程与安全检查：

1. 要求已安装并登录 `gh`（`gh auth status`）、已配置 `origin`、**工作区干净**；拒绝低于当前 `VERSION` 的版本号；若本地或远端已存在 `v<版本>` tag 或同名 GitHub Release 则直接报错退出；检查 `CHANGELOG.md` 中存在非空的目标版本小节，缺失时直接报错并提示补充；
2. 运行 `./test.sh`，测试失败不会改动任何文件；
3. 写入新的 `VERSION`，由 `./build.sh` 同步 `Resources/Info.plist`，再由 `./scripts/make-dmg.sh` 构建并挂载校验 DMG + SHA256；
4. 提交版本变更（`Release v<版本>`），推送到远端分支（默认 `main`，可用 `--branch` 或 `RELEASE_BRANCH` 覆盖）；
5. 创建并推送注解 tag `v<版本>`；
6. 把生成的 Release 说明写入临时文件，执行 `gh release create v<版本> dist/ScyroxBattery-<版本>.dmg dist/ScyroxBattery-<版本>.dmg.sha256 [额外附件] --title "ScyroxBattery v<版本>" --notes-file <临时文件> --verify-tag`。

说明：

- `--dry-run`（别名 `--print-notes`）只把目标版本的 Release 说明打印到标准输出，不做任何修改，也不要求 `gh` 登录或工作区干净；若 `dist/ScyroxBattery-<版本>.dmg` 及其 `.sha256` 已存在会使用真实体积与校验和，否则以「构建后生成」占位。
- 若要发布**当前 VERSION 对应的版本**（例如首次发布，或上一次推送 tag 后创建 Release 失败需要补发），直接运行 `./scripts/release.sh $(cat VERSION)`：版本号不变时不产生新的版本提交，但同样会测试、构建、校验、打 tag 并发布。
- 若分支推送失败不会留下 tag，可直接重跑；若 tag 推送失败脚本会自动删除本地 tag；若 Release 创建失败，脚本会打印补发命令。
- 校验已发布的 Release 与附件：

  ```bash
  gh release view v1.1.0
  gh release download v1.1.0 --pattern 'ScyroxBattery-1.1.0.dmg*'
  shasum -a 256 -c ScyroxBattery-1.1.0.dmg.sha256
  ```

- 当前已发布版本：`v1.1.0` — <https://github.com/lushengyin/ScyroxBattery/releases/tag/v1.1.0>

## 开机自动启动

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
- `kill -USR2 <pid>`：把当前运行中的应用自身窗口渲染成 PNG，并写出 `state.json` 到 `/tmp/scyrox_battery_snapshot/`（可用环境变量 `SCYROX_BATTERY_SNAPSHOT_DIR` 改目录）。包含 `status-item.png`、`popover-content.png` 及通过 WindowServer 捕获自身窗口的 `capture-status-item.png`、`capture-popover.png`；`state.json` 还包含 `chargePhase`、`chargeActivity`、`chargeStartedAt/EndedAt`、`chargeBatteryBefore/After`、`chargeUsedSeconds`、`chargeEstimatedFullRuntimeSeconds`、`chargeHistory` 等充电与续航字段，便于核对。
- `SCYROX_BATTERY_APPEARANCE=light|dark`：强制应用浅色/深色外观，便于分别截图验证。
- `SCYROX_BATTERY_DEMO_STATE=connected|charging|docked|inferred|full|disconnected|low|refreshing|receiver-off`：不依赖真实鼠标，按指定状态渲染面板与菜单栏状态项（`connected` 为 76% 已连接，`charging` 为 68% 充电中，`docked` / `inferred` 为 60% 底座充电推测状态，`full` / `dock-full` / `full-standby` 为 100% 满电待机推测状态，`receiver-off` 为接收器未连接；仅用于预览截图）。演示模式还会注入确定性的演示充电记录（`connected`/`low`/`disconnected` 有已结束记录，`charging`/`docked`/`full` 有进行中会话；这些进行中会话仅用于演示排版，真实运行时无线断开推断不会直接建立进行中充电会话），并禁用真实 `chargeSessions` 持久化，避免污染真实记录。

### 自捕获截图说明

- `docs/screenshots/state-*.png` 是 README「状态截图」使用的整理版：面板图裁切到窗口本身（透明圆角，无桌面背景），菜单栏图仅由 App 自捕获的状态项拼合。
- `screenshots/` 目录保留了历次版本（v2–v5）的自捕获原始图与真机截图（均为 App 自身窗口/状态项，透明或纯色背景），供核对；旧版包含桌面/系统菜单栏的全屏截图已移除。`screenshots/menubar-v4.png` 为浅色/深色菜单栏状态项合成预览，`screenshots/menubar-v4-1x-2x.png` 为菜单栏模板图标 1×/2× 渲染检查（含 1× 最近邻放大 4× 像素视图），`screenshots/status-item-docked.png` 为底座充电推测状态的菜单栏状态项自捕获。
- 当前工作 shell 的父进程（Orca Agents）没有"屏幕录制"TCC 权限，系统 `screencapture` 拿不到其他应用窗口和状态栏项目；因此所有截图都来自运行中 App 自身通过 WindowServer / 视图渲染的自捕获（`capture-popover.png`、`popover-content.png`、`status-item.png` 等）。

## 实测记录（本机）

### 2026-12-26 底座充电实时电量限制与充电数据修正

- 复核 S-center `app.js`：没有查询底座电量/充电状态的命令，底座充电时 `0x2E` 返回全 0 卡片且无 `0x0E`/`0x20` 通知；底座充电期间无法读取实时电量（界面保留上次电量，鼠标离开底座/唤醒后才更新真实电量）。
- 改进：鼠标离线/充电时每 5 秒快速轮询卡片，`0x2A` 重连立即读取；底座推断在面板中显示为「可能正在充电…（推测，待确认）」，实时显示开始时间与已充时长；底座推断持久化到 `chargePendingInference`，重启后保留开始时间；显式 `0x2A` 断开事件用于修正推断开始时刻，避免把之前闲置时间算进充电时长。
- 数据展示修正：`电量变化` 在充后尚未掉电时显示本次充电变化（如 `15% → 55%`），掉电后显示 `充后 → 当前`；`充电时长` 悬停显示平均充电速度（如 `15% → 55%（+40%），平均约 100%/小时`）；推断完成后的 `batteryAfter` 仍需经过电量上升校验，避免休眠伪会话影响已使用时长、电量变化与续航估算。
- 验证：`./test.sh` 全部通过（367 项 PASS，`ALL PASS`，新增底座推断持久化/重启恢复/显式断开时刻/真实 15%→55% 24 分钟场景/电量变化与充电速度格式测试）；`./build.sh` 构建并 ad-hoc 签名成功。

### 2026-12-24 修复休眠被误判为充电

- 问题：鼠标休眠/闲置时无线链路断开被「底座充电推测」当成正在充电，轮询空白卡片持续刷新 `lastSeenAt`，跨夜闲置被记成十几个小时的充电会话，重启后「上次充电」显示成昨天、电量变化与续航估算全部失真。
- 修复：`ChargeTracker` 不再因无线断开直接创建/累计充电会话；离线区间只作为待确认推断，重连后仅在电量确实上升且时长 ≤ 12 小时时补记；确定性充电在超过 2 分钟无新观测时拆分会话，系统睡眠/退出期间的间隔不计入；加载时清洗历史休眠伪会话与异常时长；`ChargeSummary` 不再把未确认的推测状态显示成正在累计充电。
- 验证：`./test.sh` 新增休眠间隔、跨天、陈旧会话、正常短充、无数据间隔、系统睡眠、清洗历史等场景并全部通过（`ALL PASS`）；`./build.sh` 构建并 ad-hoc 签名成功。

### 2026-12-20 充电记录与续航（v1.1.0）

- `./test.sh`：新增充电会话状态机与持久化、续航估算/格式化测试后全部通过（`ALL PASS`），既有协议/状态机/上次电量测试保持通过。
- `./build.sh`：构建并 ad-hoc 签名 `build/ScyroxBattery.app` 成功；`./scripts/release.sh 1.1.0` 打包 DMG 并在挂载校验中通过 `codesign --verify --deep --strict`。
- 真机重启验证：将新版本安装到 `/Applications/ScyroxBattery.app` 后重启，鼠标在线 95%、未充电；自捕获 `state.json` 显示 `receiverConnected=true`、`mouseConnected=true`、`battery=95`、`charging=false`、`chargePhase="none"`、`chargeSessionCount=0`、`chargeHistory=[]`，`defaults read dev.scyroxbattery.menubar` 中没有 `chargeSessions`（没有误建会话）。验证中发现并修复了一个恢复期问题：启动/唤醒时仅由持久化上次电量推导出的「推测充电」状态没有新的设备观测时间戳，曾会误建约 0.06 秒的空会话；现在 `ChargeTracker` 只对带新 `lastUpdate` 的真实设备观测开始/结束会话。
- 演示钩子自捕获：`SCYROX_BATTERY_DEMO_STATE=connected|charging|docked|full|low|disconnected|receiver-off` 分别生成 `docs/screenshots/state-*.png`（均为 680px 宽的 App 弹窗内容自捕获，仅窗口本身、透明圆角，无桌面/程序坞/其他窗口），`state.json` 同步包含 `chargePhase`、`chargeActivity`、`chargeLastTimeText`、`chargeEstimateText` 等字段用于核对；这些图中的充电记录为确定性的演示注入值，不代表真机实测充电。
- 真机上的完整「放上充电座 → 离开充电座」充电会话本轮没有重新执行（鼠标在线使用中）；状态机对真实捕获报文（全 0 卡片、`0x2A` 断开/连接、`0x0E` 瞬态 99% → 55%）的覆盖见 `Tests/main.swift` 中的集成测试。

### 2026-12-19 协议与底座充电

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
  - 真机验证（19:24，重启恢复）：鼠标在充电座上（接收器卡片为全 0，`mouseConnected=false`）时重启 `/Applications/ScyroxBattery.app`。真机在 19:21 连接时曾写入 `lastKnownBattery=100`、`lastKnownBatteryAt=2026-12-19T11:22:17Z`；重启后 `state.json` 显示 `receiverConnected=true`、`mouseConnected=false`、`inferredDockCharging=false`、`hasLastKnownFullBattery=true`、`lastKnownBattery=100`、`displayBattery=100`、`isShowingLastKnownBattery=true`、`statusItemTitle="100%"`，面板显示「可能已充满（推测）」与「100%（上次）」，原图见 `screenshots/popover-v5-restart-docked-full.png`（v1.1.0 的 `docs/screenshots/state-dock-full.png` 已改为演示钩子重新捕获、含「充电与续航」卡片）。
  - 真机验证（19:24，<100% 重启恢复，种子测试值）：将 `UserDefaults` 临时改为协调者批准的种子值（`lastKnownBattery=70`，取自 16:57 真机实际观测；`lastKnownBatteryAt` 为测试时刻）后在鼠标仍位于充电座时重启 App，日志显示 `restored lastKnownBattery=70`，`state.json` 显示 `receiverConnected=true`、`mouseConnected=false`、`inferredDockCharging=true`、`lastKnownBattery=70`、`displayBattery=70`、`isShowingLastKnownBattery=true`、`statusItemTitle="70%"`，面板显示「可能正在充电（推测）」与「70%（上次）」，原图见 `screenshots/popover-v5-restart-docked.png`（v1.1.0 的 `docs/screenshots/state-dock-inferred.png` 已改为演示钩子重新捕获、含「充电与续航」卡片）。验证后已恢复真机实际持久化的 100% 记录并正常重启，安装的 App 中没有残留种子值。
  - 持久化实测（19:21）：新版本运行且鼠标在线 100% 时，`defaults read dev.scyroxbattery.menubar` 可见 `lastKnownBattery = 100` 与 `lastKnownBatteryAt`；每次 30 秒轮询到有效读数都会刷新读取时间。`<100` 时鼠标唤醒瞬态 `0x0E`(99) 仍会按原逻辑被当作读数（与单测一致）；v1.1.0 起充电会话的「充后电量」会过滤唤醒后 0.5 秒内的瞬态 99%（`lastKnownBattery` 的既有行为保持不变）。
- 其他 SCYROX 型号共用同一套 S-center 协议（`protocol.js` 中 VID `0x395A` / `0x2FE3`，PID 奇数为鼠标、偶数为接收器），但本应用只在 V12L Ultra 接收器（`0x0008`）上实测过；其他型号的厂商接口 UsagePage 或报告格式若有差异，可能需要调整匹配条件。
- 面板中"鼠标设备"显示 `0x395A:0x0009` 是设备卡片原样返回的值，和 products.js 里 V12L Ultra 的 `mousePid: 7` 不一致（可能是本机固件/配对上报差异），不影响电量读取。

## 文件结构

```text
Sources/
  main.swift                应用入口（NSApplication, accessory）
  AppDelegate.swift         状态栏项、弹窗、调试信号/自捕获
  AppModel.swift            SwiftUI ObservableObject、开机自启动（SMAppService）
  PopoverView.swift         弹出面板界面（含主卡片鼠标液位图标）
  MenuBarIcon.swift         菜单栏鼠标形状模板图标（矢量绘制，填充=电量，充电闪电）
  MouseGlyphGeometry.swift  鼠标轮廓/滚轮/闪电矢量路径（面板与菜单栏共用）
  HIDController.swift       IOHIDManager/IOHIDDevice 枚举、打开、轮询、通知、唤醒/重插
  DeviceState.swift         状态模型、上次电量持久化（BatteryHistoryStore）与状态行电池图标映射
  ChargeSession.swift       充电会话状态机、续航估算/格式化、充电记录持久化（ChargeHistoryStore）
  Protocol.swift            64 字节报文构造/校验/解析
Tests/main.swift            协议解析 / 状态机 / 上次电量与充电会话持久化 / 续航估算与格式化自测
Resources/Info.plist        应用 Info.plist（LSUIElement；版本由 build.sh 从 VERSION 写入）
Resources/AppIcon.icns      应用图标
icon/                       图标源文件与生成脚本
VERSION                     当前版本号（单一来源，当前 1.1.0）
build.sh                    构建 + ad-hoc 签名 -> build/ScyroxBattery.app
test.sh                     运行协议/状态机测试
scripts/make-dmg.sh         构建并打包校验 dist/ScyroxBattery-<版本>.dmg + SHA256
scripts/release.sh          发版：读取 CHANGELOG 更新内容/测试/更新版本/构建 DMG/提交/tag/推送/GitHub Release
CHANGELOG.md                更新日志（每个版本一节；发版时必须先新增目标版本小节）
docs/screenshots/           README 状态截图（仅 App 窗口/状态项自捕获）
screenshots/                历史自捕获原始截图（仅 App 窗口/状态项）
README.md                   本文件
```
