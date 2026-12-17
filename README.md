[简体中文](README.md) | [English](README.en.md)

# MicroDuck Studio for iOS

原生 iOS / iPadOS 客户端（SwiftUI + SceneKit + GameController），用于连接鸭子上的官方 **Microduck Studio** 后端（Starlette 提供的 `/ws` 实时协议与 `/api/*` HTTP API），在 iPhone / iPad 上查看状态、遥控、调舵机、管理动作与模型，并进入官方 Studio 的其余功能页面。

- 默认服务器：`http://10.42.0.1:8000`（鸭子热点地址），也支持局域网 IP、mDNS / 主机名以及 `https://` 地址。
- 最低系统：**iOS / iPadOS 17.0**；Swift 5；仅 iPhone / iPad（未启用 Mac Catalyst / Mac Designed for iPad）。
- 工程由 **XcodeGen** 生成，生成物 `MicroDuckStudio.xcodeproj` 已包含在目录中，也可以随时重新生成。
- 功能对照见 [FEATURE_MATRIX.md](FEATURE_MATRIX.md)，协议细节见 [PROTOCOL.md](PROTOCOL.md)，App Store 上架与审核说明见 [APP_STORE_REVIEW.md](APP_STORE_REVIEW.md)。
- 隐私政策（GitHub Pages）：https://jianwwpro.github.io/share/s/microduck-studio-privacy/ ，本地源文件 `legal/PRIVACY_POLICY.md`
- 用户协议（GitHub Pages）：https://jianwwpro.github.io/share/s/microduck-studio-terms/ ，本地源文件 `legal/TERMS_OF_SERVICE.md`

> **状态说明**：本工程已通过 `xcodebuild` 模拟器编译验证，但当前环境无法访问真实鸭子（`http://10.42.0.1:8000` 不可达），**尚未做真机联调**。此外，本 iOS 版并未实现官方 Studio 的全部功能，未实现与部分实现的清单在下方和 [FEATURE_MATRIX.md](FEATURE_MATRIX.md) 中逐项列出，请务必先阅读。

---

## 安全提示（真实机器人）

本 App 控制的是真实舵机驱动的机器鸭，操作不当可能造成夹伤、碰撞或设备损坏：

- **急停 / 卸力**：每个页面右上角都有「卸力」按钮，通过 WebSocket 发送 `relax`。发生危险时优先使用它或直接切断鸭子电源；不要让 App 成为唯一的安全措施。
- **舵机页**：进入页面会自动尝试 `servo.open` 接管总线并让主程序暂停；离开页面会发送 `servo.close {if_idle:true}`。接管、扫描、设目标位、扭矩开关都可能让舵机突然运动，**进入前先扶稳鸭子、清空周围空间**。若离开时仍有舵机保持使能，后端会保留会话而不会强行卸力。
- **标定 / 写进主程序**：`calib.op commit` 会先让全部舵机卸力并重启主程序（约 20 秒）。提交前必须双手扶稳鸭子，桌面稳固、周围无障碍；重启期间不要松手。
- **动作、更多动作、玩法、走路体检**：都会真实驱动鸭子。开始前确认站姿稳定、地面和周围空间安全；宠物和小孩不要靠近。
- **手柄与遥控**：摇杆模式下手柄输入会直接传给后端。切页、失焦或断开时客户端会停止发送并尝试刹车，但不能代替人工看护。
- **IMU / 标定调试**：只在扶稳鸭子时操作；读数错误可能导致站立或行走异常。
- **软件更新 / 恢复备份 / 安全关机**：会重启服务、重启主程序或卸力。执行期间不要断电；关机后等待至少 20 秒并确认系统停止后再拔电。
- **配网**：切换 WiFi / 热点会断开当前连接，客户端需要手动更新服务器地址并重连；如果不知道如何连回鸭子热点，不要贸然切换。
- **电池**：电量是按舵机电压估算的提醒，误差约 ±15%，**不会自动停机**；低电量请自行断电。
- **日志 / 诊断 / 备份**：诊断包、备份可能包含网络、配置与 API Key，请只分享给可信对象。

---

## 环境要求与构建

已验证环境：

- macOS + **Xcode 27.3**（Build 27C47）
- **XcodeGen 2.47.0**
- iOS 17.0+ Simulator SDK

```bash
cd ios/MicroDuckStudio
xcodegen generate
xcodebuild -project MicroDuckStudio.xcodeproj \
  -scheme MicroDuckStudio \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/MicroDuckStudio-DD \
  build
```

最近一次验证结果为 `** BUILD SUCCEEDED **`（无 Swift 编译错误或警告；仅 Xcode 工具链输出一条 `appintentsmetadataprocessor` 的 AppIntents 元数据跳过提示，因为工程未使用 AppIntents）。

也可以直接用 Xcode 打开 `MicroDuckStudio.xcodeproj`：

1. 选择 `MicroDuckStudio` scheme 和任意 iOS 17+ 模拟器或真机。
2. 真机运行需要在 target 的 Signing & Capabilities 里选择自己的 Team；Bundle Identifier 默认是 `com.microduck.studio`，可按需修改 `project.yml` 后重新 `xcodegen generate`。
3. `Info.plist` 已包含 `NSLocalNetworkUsageDescription`，并允许本地网络与 HTTP 明文（`NSAllowsArbitraryLoads` / `NSAllowsLocalNetworking`），因为官方 Studio 常以局域网 `http://<鸭子的 IP>:8000` 或热点地址提供服务。若使用官方自签 HTTPS，需要先在 iOS 中安装并信任对应本地 CA。

---

## 运行与连接

1. 手机先连上鸭子的 WiFi 热点（默认 `Microduck-xxxx`，初始密码通常是 `microduck`，以鸭子上实际配置为准），或与鸭子处于同一局域网。
2. 首次打开 App 会请求 `/api/session`：
   - 鸭子未设置网页登录密码时，会话直接有效，进入主界面；
   - 鸭子已设置密码时，进入登录页，输入服务器地址和网页登录密码（可选「记住登录 30 天」）。
3. 登录后客户端自动连接 WebSocket `/ws`，发送心跳并接收 `hello / state / servo / imu / tune / pad / log / result / commit / hb` 消息。
4. 连接断开时会以 1–8 秒退避自动重连，并在重连前重新检查 `/api/session`；若收到 `4401` 或 HTTP 401，则回到登录页。
5. 登录页和「更多 → 服务器与安全」都提供 **扫描当前局域网**：探测本机所在 /24 网段 8000 端口的 `/healthz`，列出发现的 Studio；点一下即可填入地址（登录页会自动检查会话）。首次使用会请求 iOS 本地网络权限。
6. 可在「更多 → 服务器与安全」中修改地址、保存并重连，或设置 / 修改 / 清除网页登录密码。

> 网页登录密码（至少 6 位）是官方 `/api/ai`（含 TTS）与 SSH 的「打开密码登录 / 登记公钥」等操作的后端前置条件；麦克风与语音蓝牙接口是否要求网页密码以鸭子后端实际版本为准。网页登录密码与 SSH 系统账号密码互相独立。

> **没有真实鸭子 / App Store 审核**：连接页提供「进入演示模式（无需硬件）」，使用 `Core/DemoData.swift` 的内置样例数据浏览主界面、3D 模型和各功能页面，不访问网络、不控制真实机器人；**演示模式不包含 AI 与语音功能**（「更多」中隐藏入口，`/api/ai` 返回不可用）。界面顶部橙色横幅会始终标明演示模式，可随时退出回到连接页。审核说明模板见 [APP_STORE_REVIEW.md](APP_STORE_REVIEW.md)。

---

## 页面结构

主导航为 5 个 Tab，其余官方功能统一收在「更多」中：

| 入口 | 内容 |
|---|---|
| **总览** | SceneKit 实时 3D 鸭子与重力/关节姿态、回正视角；可从当前 Studio 同步 `/model/model.json` + `/model/meshes.bin` 或恢复内置模型；站起 / 坐下 / 停止动作 / 自主开关；状态仪表（姿势、电池、舵机、IMU、控制循环、手柄、CPU、网络）；上手清单标记；待办；原始 state JSON。 |
| **手柄** | 虚拟双摇杆（走路 / 转头）、开启/关闭遥控、站起/坐下/开始走/停止/走一小步/停下站好、前滚翻/捡东西/叫一声/打招呼快捷动作；iPhone 连接的 MFi / Xbox / PlayStation 等实体手柄摇杆与 A/B/X/Y 叠加映射。 |
| **舵机** | 进入自动 `servo.open`、离开自动 `servo.close {if_idle:true}`；总线/舵机状态、急停卸力、扫描、全部扭矩、15 颗舵机行（位置/角度/电压/温度/状态与滑杆 `goal`）、官方姿势（零位 / 站姿 / 坐姿 / 折叠）、灵动开关、停止运动、保存 / 调用 / 删除姿态、**新舵机编号**（找舵机 0–253、选择要改的舵机与目标位置、写 ID 后自动重新扫描）、`servo.op` 原始指令。 |
| **动作** | 模型库中的技能/手动动作执行（`pad.op skill`）、更多动作（倒立 / 跳）的停止与 P 调节、原始 `/api/models/op` 指令与模型库快照。 |
| **更多** | 标定 / 写进主程序、IMU 安装方向、走路体检、调参、模型库、玩法、手柄按键、传感器、配网、软件更新、AI 与语音、SSH 远程登录、电池、日志与诊断、服务器与安全、界面语言、退出登录。 |

各页面的逐项完成度与限制见 [FEATURE_MATRIX.md](FEATURE_MATRIX.md)。

---

## 目录结构

```text
ios/MicroDuckStudio/
├── project.yml                         # XcodeGen 工程描述（Swift 5，iOS 17+）
├── MicroDuckStudio.xcodeproj/          # xcodegen 生成的 Xcode 工程
├── README.md                           # 中文 README
├── README.en.md                        # English README
├── FEATURE_MATRIX.md                   # 官方功能对照与完成度（诚实标注 partial / 未实现）
├── PROTOCOL.md                         # 官方 /ws 与 /api/* 协议摘要
├── APP_STORE_REVIEW.md                 # App Store 上架检查、演示模式说明、审核备注与隐私政策草稿
├── legal/
│   ├── PRIVACY_POLICY.md               # 隐私政策（已发布到 GitHub Pages）
│   └── TERMS_OF_SERVICE.md             # 用户协议（已发布到 GitHub Pages）
└── MicroDuckStudio/
    ├── Info.plist                      # 本地网络用途、仅局域网 ATS 例外、出口合规声明
    ├── PrivacyInfo.xcprivacy           # 隐私清单（不跟踪；UserDefaults 理由 CA92.1）
    ├── Assets.xcassets/                # AppIcon（1024×1024）
    ├── App/
    │   └── MicroDuckStudioApp.swift    # 入口、启动会话检查、登录门控、前后台可见性
    ├── Core/
    │   ├── JSONValue.swift             # 动态 JSON 解析、[String: JSONValue] 读取辅助
    │   ├── Models.swift                # StudioState / ServoSnapshot / IMUSnapshot 等模型
    │   ├── StudioClient.swift          # HTTP / WebSocket / 心跳 / 重连 / 命令回执 / 模型同步 / 演示模式
    │   ├── DemoData.swift              # 演示模式内置样例数据与模拟响应（不访问网络）
    │   ├── GamepadManager.swift        # GameController 实体手柄接入
    │   ├── LANScanner.swift            # 局域网扫描发现 Studio（/24 + /healthz）
    │   └── Localization.swift          # 运行时本地化：跟随系统 / 简体中文 / English
    ├── UI/
    │   ├── Components.swift            # 卡片、按钮、Banner、导航行、顶栏卸力等
    │   ├── Duck3DView.swift            # SceneKit 官方 CAD 鸭子模型、模型缓存（失败时降级简化几何体）
    │   ├── LanScanPanel.swift          # 登录页 / 设置页复用的局域网扫描面板
    │   └── RawCommandCard.swift        # 原始 JSON 指令入口卡片
    ├── Features/                       # 22 个功能页面 / 导航壳文件（见下）
    └── Resources/
        ├── model.json                  # 官方鸭子模型元数据
        ├── meshes.bin                  # 官方鸭子网格（约 2.7 MB）
        ├── en.json                     # English 翻译词典
        ├── MODEL_NOTICE.md             # 模型来源与 Apache-2.0 说明
        ├── en.lproj/InfoPlist.strings  # English Info.plist 文案
        └── zh-Hans.lproj/InfoPlist.strings # 中文 Info.plist 文案
```

`Features/` 主要文件：`LoginView`、`MainShell`、`DashboardView`、`GamepadView`、`ServosView`、`ActionsView`、`MoreView`、`CalibrationView`、`ImuView`、`TuneView`、`CheckView`、`ModelsView`、`PlayView`、`PadKeysView`、`SensorsView`、`NetworkView`、`UpdatesView`、`AISettingsView`、`SshView`、`BatteryView`、`LogsDiagnosticsView`、`ServerSettingsView`。

---

## 实现要点

- **连接与认证**：HTTP 请求带同源 `Origin` 与登录后的 `X-CSRF`；Cookie 通过 `URLSession` 共享存储自动管理。WebSocket `/ws` 连接时附上 Cookie 与 `Origin`，处理 `4403`（来源不对）、`4401`（未登录 / 会话过期）、`4408`（心跳超时）关闭码。
- **心跳**：连接打开后每秒发送 `{t:"hb", seq, visible, route, pad_visible, diagnostics_visible}`；切 Tab、进出手柄页、打开日志诊断页、前后台切换时立即补发。打开日志与诊断页时客户端以总览路由 + `diagnostics_visible:true` 让后端推送诊断所需数据，离开后恢复当前路由。
- **命令模型**：所有实时控制通过 `{t:"cmd", id, name, args}` 发送并等待同 `id` 的 `{t:"result", id, ok, reason, data}`；客户端为每个命令维护超时保护。
- **3D 姿态**：`Duck3DView` 读取打包的官方 `model.json` / `meshes.bin`，按后端 `state` 中的 15 个关节角与重力向量驱动骨架/关节，执行 Z-up 到 Y-up（绕 X 轴 -90°）转换；加载失败时降级为简化几何体鸭子，不影响其它功能。
- **原始 JSON 指令**：对于页面上尚未做成完整表单的后端能力，保留与官方 `/ws`、`/api/*` 一致的原始指令入口，并在页面和文档中明确标注 partial，方便排障和与原版后端联调。
- **错误处理**：后端非 2xx 或 `{ok:false}` 时展示 `error/reason` 字符串；`UpdatesView` 仅展示 `opError` 文本，不展开完整错误 JSON；`ServerSettingsView` 的备份恢复若被维护阻塞条件拒绝，会直接显示后端返回的错误。
- **本地化**：界面文案统一经 `L(...)` 运行时查找 `Resources/en.json`；`AppLanguage` 持久化「跟随系统 / 简体中文 / English」并在切换后刷新根视图；`InfoPlist.strings` 提供本地化的本地网络权限说明。

---

## 3D 模型与许可

`Resources/model.json`、`Resources/meshes.bin` 与 `Resources/MODEL_NOTICE.md` 来自官方 `software/studio/web/model/` 资源。模型来源与许可详见同目录 `MicroDuckStudio/Resources/MODEL_NOTICE.md`：

- `model.json` 与 `meshes.bin` 由 `apirrone/microduck_rl` 的 Microduck 机器人 MJCF 与 STL 资产转换而来，遵循 **Apache License 2.0**；网格为 Pollen Robotics 官方 Microduck CAD 导出，仅保留可见外形。
- 这两个文件通过 XcodeGen 的 `buildPhase: resources` 真正复制进 App bundle，并带有按 30° 折边角生成的法线；如果内置模型与鸭子上的 Studio 版本不一致，可在总览「这台鸭子」里点 **从 Studio 同步模型**，从当前 Studio 的 `/model/model.json` + `/model/meshes.bin` 拉取并缓存到 Application Support（失败会回退内置模型；「恢复内置模型」可清除缓存）。
- 本工程未打包官方动作页的 `stills/*.webp` 缩略图。

---

## 已知限制与未实现功能

以下内容**没有完成或只完成了一部分**，不是完整功能对等版。逐项对照见 [FEATURE_MATRIX.md](FEATURE_MATRIX.md)。

### 未实现

- **摄像头实时画面（WebRTC / `/media-ws`）**：传感器页只展示 `/api/camera`、`/api/tof` 状态与 ToF 8×8 网格、开关和原始 JSON，不播放实时视频，也不发送/接收 WebRTC 信令。
- **官方 TTS 语音回复设置 / 试听**：`/api/ai` 的 `tts_get / tts_save / tts_test / tts_preview / tts_stop` 未接入；没有音色配置、鸭子扬声器试听或自动朗读开关。
- **AI 动作工具与 AI 摄像头输入**：文字试聊固定 `allow_camera:false`，不显示 `camera_image`，也不提供 AI 动作/工具配置界面。
- **网页动作录制、回放与灵动**：没有录制时间轴、坐站步骤回放、循环播放、保存/改名/删除动作片段、独立灵动控制；`/api` 或 `pad.op` 里对应的 motion/recording 能力没有可视化入口。（舵机页的「灵动」开关只是官方舵机页的 `servo.op idle`，不等同于网页动作录制页的灵动。）
- **官方情绪列表（13 种 `robot.do` 情绪）**：未提供可点击的官方情绪播放按钮；动作页只列出模型库技能、手动动作与内置技能。
- **手机说话 `/m` 与板载 ASR**：不提供 `/m` 手机录音页、`/api/asr` 上传识别，也没有处理 `/ca.crt` 安装引导。
- **配网后的自动新地址探测 / 切换**：网络切换导致断线后，本 App 不会自动扫描并跳转到鸭子的新地址；需要用户重新连接热点并手动在「服务器与安全」修改地址、重连。
- **俄语（Русский）**：App 界面支持简体中文 / English，但未提供官方网页的 Русский。

### 部分实现（partial）

- **舵机高级调试**：页面上可直接完成扫描、15 颗舵机目标位、官方姿势、灵动开关、停止、扭矩开、卸力、保存/调用/删除姿态，以及「新舵机编号」（找舵机、选目标位置、写 ID）；中位校准、方向、P/D、限力、寄存器等其余官方高级操作不在图形表单中，仅能通过 `servo.op` 原始 JSON 卡片发送。
- **手柄按键页**：支持读取状态与 live 数据、保存/清空/恢复默认配置、按键测试，以及原始 JSON 请求；没有官方网页那种在按键图上拖拽改键的可视化编辑，改为直接编辑配置 JSON 并交给后端官方校验。
- **实体手柄重新映射 / 校准**：手机接入的实体手柄仅将双摇杆与 A/B/X/Y 映射到站起/坐下/开始走/停止，并与虚拟摇杆叠加；没有完整的官方实体手柄重映射 / 校准流程。官方网页手柄页的复杂配对向导也未实现。
- **IMU 标定**：提供实时读数、hold、单步 verify（携带 `mount_wxyz`）、redo 会话、粗校分步采数、类型选择与原始 `imu.op`；**不会自动组装完整 5 向采集样本并执行 solve**，完整 solve/import-mount 需通过原始 JSON 指令完成。
- **走路体检**：支持录制、保存/丢弃、固定指令走、首页/报告精简展示、记录留存/备注/落点/导出/删除；与官方完整报告中的步态拆解图表、多段对比图相比是精简版，且导出以页内 JSON 复制为主。
- **配网**：扫描、连接、忘记、开启/关闭热点已实现，但切换后无法自动发现并切换新地址。
- **AI 与语音**：已实现 AI 连接管理与测试、文字试聊（含近期上下文且不持久化）、麦克风输入源切换与自测 `start/stop/keepalive`、语音蓝牙 `scan/stop-scan/pair/connect/disconnect/forget/reboot` 以及蓝牙录音组件安装；但**无 TTS、AI 摄像头、完整语音配对向导和麦克风实时电平/试听反馈**，整页在界面中标注 partial。
- **上手清单**：支持「已完成 / 跳过 / 取消」以及需要二次确认的步骤；没有为每一步提供官方网页的「去做」直达对应页面的按钮（仅提供前往「标定 / 写进主程序」的入口）。
- **动作页**：技能执行、装上/卸下与更多动作停止、P 调节可用，但没有完整动作详情、参数表单与动作库/情绪分类页面；详细管理和安装通过模型页/原始指令完成。
- **软件更新**：网页/语音更新、主程序 native 更新/恢复/回退、离线 `.tar` 上传均已封装；非 2xx 错误仅显示 `error` 文本，不在界面展开原始错误 JSON。
- **调参**：与当前官方版本一致，后端 `cap.can_edit` 为 false 时只读展示调参状态与运行/手感指标；支持保存鸭子重量 `save_body`。不提供直接改舵机/行走参数的假按钮。
- **总览**：3D 模型、仪表和待办均依赖后端 `state` 是否提供相应字段；未启用台架/模拟模式时，缺字段会显示 `—` 或空状态。

### 与官方网页的形态差异

- 官方是单页 Web（Preact + Three.js）多页面布局；本 App 是原生 SwiftUI，使用 5 个底部 Tab + 「更多」聚合页重新组织入口。
- 界面支持简体中文 / English（默认跟随系统，可在「更多 → 界面语言」切换）；未实现官方网页的 Русский。
- 原网页的图表、缩略图、部分拖拽交互、WebRTC 播放器、TTS 播放控件等未移植。

### 官方当前也受限的能力

- 官方 README 明确写明「还不能的（下一版）」包括*在网页上改调参/手感参数*；当前后端通过 `cap.can_edit=false` 限制为只读，本 App 与官方现状一致。
- 真机行为受鸭子上的 Studio / robotd / 小助手 / 驱动版本影响；部分接口在台架模式或未安装对应服务时返回 404/503，界面会显示后端错误原因。

---

## 验证记录

- `xcodegen generate`：成功生成 `MicroDuckStudio.xcodeproj`。
- `xcodebuild ... -sdk iphonesimulator ... build`：`** BUILD SUCCEEDED **`（Xcode 27.3，iOS 17.0 deployment target；无 Swift 编译警告，仅 AppIntents 元数据跳过提示）。
- 已逐项核对官方 `software/studio` 的 HTTP 路由与 iOS 客户端调用，结果见 [FEATURE_MATRIX.md](FEATURE_MATRIX.md)。
- **未验证**：真实鸭子联调、真实舵机动作、真实 WebSocket 推送节奏、配网切换、更新重启、备份恢复、SSH、AI 云端连通性。请在真实硬件上先从总览/舵机急停与只读页开始测试。
