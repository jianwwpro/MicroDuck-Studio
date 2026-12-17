# 功能对照表：官方 Studio vs. MicroDuck Studio for iOS

本表对照官方 `software/studio`（Starlette 后端 + Preact / Three.js 前端）的功能与协议，逐项列出本 iOS 工程的完成度。

> **如何理解状态**
>
> - ✅ **已实现**：iOS 上有对应的界面或操作入口，并按官方 `/ws`、`/api/*` 协议调用；复杂页面同时保留原始 JSON 入口。
> - 🟡 **部分实现（partial）**：主流程可用，但缺少官方网页中的完整表单、可视化交互、向导或某些子功能；页面上会明确标注。
> - ❌ **未实现**：本 iOS 版本没有对应界面或协议调用（不代表鸭子上没这个功能）。
>
> **验证范围**：本工程已通过 Xcode 模拟器编译，但尚未在真实鸭子上联调。下表的“已实现”指代码和界面已完成、协议字段已对照官方源码核对，不等于硬件行为已验收。接口最终行为以后端版本为准。

---

## 1. 登录、会话与连接

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 默认访问地址 `http://10.42.0.1:8000`，可填局域网 IP / 主机名 / `https://` | ✅ | `LoginView` 与「更多 → 服务器与安全」都可修改服务器地址并保存；`StudioClient` 统一处理 HTTP、WebSocket 与同源 `Origin`。 |
| 扫描当前局域网发现 Studio 并填入地址（配对） | ✅ | 登录页和服务器设置页都有「扫描局域网 Studio」：枚举 `en*` 接口所在 /24（最多两个网段），并发探测 `http://<ip>:8000/healthz`，识别 `ok + suite_version/runtime_root` 的 Studio 并列出；登录页点选后自动检查会话。首次使用请求 iOS 本地网络权限。不会跨网段/自动识别路由器后继续追踪（切换 WiFi 后需重新扫描或手动填地址）。 |
| `GET /api/session` 检测未设密码 / 已登录 / 未登录 | ✅ | 启动时先请求 `/api/session`。无密码时直接进入主界面；已设密码而未登录时进登录页并显示 `has_password`。 |
| `POST /api/login` 登录，支持「记住登录」与失败退避 `wait` | ✅ | 登录页可勾选「记住登录 30 天」；失败时显示后端 `error` 和剩余等待时间。 |
| Cookie + CSRF 会话，401 回到登录页 | ✅ | 使用 `URLSession` 共享 Cookie、`X-CSRF` 和 `Origin`；非登录接口返回 401 时回到登录页并断开 WebSocket。 |
| `POST /api/logout` 退出当前登录 | ✅ | 「更多」页最底部及「服务器与安全」页均可退出；仅注销当前手机会话，不停止鸭子。 |
| `POST /api/password` 设置 / 修改 / 清除网页密码（至少 6 位，两次一致） | ✅ | 设置或清除网页密码后刷新会话；设置网页密码是 AI、SSH 等能力的后端前置条件。 |
| WebSocket `/ws` 握手校验、心跳、自动重连、4401 / 4403 / 4408 处理 | ✅ | 连接带 Cookie 与 `Origin`，每秒发送心跳；退避 1–8 秒重连；收到 4401 回登录页。4403（来源校验失败）按断线处理并重试；4408 为服务端心跳超时关闭。 |
| 跟随前端路由决定推送频率 | 🟡 | iOS 心跳的 `route` 只有 `/`、`/pad`、`/servos`、`/actions`、`/settings`，**没有独立的 `/imu` 路由**。IMU 页按服务端对非 `/imu` 页面的 0.5 秒节奏接收快照；进入日志诊断页时改发 `route:"/"` + `diagnostics_visible:true`，离开恢复。 |
| 无硬件演示模式 / App Store 审核体验 | ✅ | 连接页可进入「演示模式（无需硬件）」：使用内置样例状态、模型、舵机与模拟命令，覆盖总览 3D、手柄、舵机、动作及「更多」各页面；不访问网络、不控制真实机器人。**演示模式不包含 AI 与语音功能**（隐藏「AI 与语音」入口，`/api/ai` 返回不可用）。主界面顶部常驻橙色演示横幅与退出按钮。说明见 `APP_STORE_REVIEW.md`。 |
| 多语言（简体中文 / English） | ✅ | 支持简体中文 / English，默认跟随系统，也可在「更多 → 界面语言」切换；不提供 Русский。新文案通过 `L(...)` 与 `Resources/en.json` 查表。 |

---

## 2. 总览

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 3D 鸭子实时姿态（官方 CAD 模型、15 个关节、重力方向） | ✅ | `Duck3DView` 使用 SceneKit 加载随 App 打包的 `model.json` / `meshes.bin`（已在 `project.yml` 用资源构建阶段正确复制进 bundle），按 `state` 中的关节角与重力驱动，做 Z-up → Y-up（绕 X 轴 -90°）转换，法线按 30° 折边角生成；有「回正视角」按钮。资源异常时降级为简化几何体鸭子。 |
| 从当前 Studio 同步 3D 模型 / 恢复内置模型 | ✅ | 总览「这台鸭子」中可点「从 Studio 同步模型」，通过 `GET /model/model.json` + `GET /model/meshes.bin` 下载并校验后缓存到 Application Support，随后 3D 视图重新加载；加载失败会回退内置模型，「恢复内置模型」清除缓存。适用于 Studio 模型版本更新或与内置模型不一致的情况。 |
| 姿势、电池、舵机、IMU、控制循环、手柄、CPU、网络仪表 | ✅ | 总览的 8 个仪表格读取 `state`；缺字段显示 `—`。 |
| 站起 / 坐下 / 停止动作 / 自主开关 | ✅ | 分别调用 `pad.op stand/sit/stop` 与 `autonomous {on}`；急停「卸力」固定在顶栏。 |
| 待办 / 需要注意、关于本鸭、Studio 版本、急停状态 | ✅ | 展示 `state.todo`、版本、连接状态、`estop` 状态，并可跳转「日志与诊断」。 |
| 上手清单：查看准备情况、6 步列表、下一步提示 | ✅ | 展示 `state.onboarding`，状态变化时接受后端 `onboarding_same` 省略优化并沿用上次缓存。 |
| 上手清单：「已完成 / 跳过 / 取消」及后端要求的二次确认 | ✅ | 通过 `onboard.op {op:"done"|"skip"|"undone"|"unskip", step, confirmed?}` 操作；`confirmed` 只在需要时发送。 |
| 上手清单：每步「去做 / 重新做」直达对应页面 | 🟡 | 仅提供「去标定 / 写进主程序」入口（日志入口在“关于”卡片），没有为每一行提供官方网页那种按步骤跳转到舵机 / IMU / 手柄 / 配网等页面的按钮。 |
| 完整 `state` JSON 调试查看 | ✅ | 总览底部可展开原始 `state`。 |

---

## 3. 手柄 / 遥控

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 手柄页进入时通知 `pad_visible` / 驱动初始化，离开时停止驱动 | ✅ | 进入发 `pad.op drive {open:true}` 并设 `pad_visible=true`；离开发 `pad.op stop`、`pad.op drive {on:false}` 并清 `pad_visible`。 |
| 虚拟双摇杆：走路（drive）与转头（head）模式 | ✅ | 自绘虚拟摇杆；约 10 Hz 发送 `pad.op sticks {mode, lx, ly, rx, ry, seq}`；松手/失焦/切页会发停止与回中。 |
| 站起 / 坐下 / 开始走 / 停止 / 走一小步 / 停下站好 | ✅ | 通过 `pad.op` 调用。 |
| 快捷技能与叫声（前滚翻、低头捡东西、叫一声、打招呼） | ✅ | 走 `pad.op skill {name}` 与 `pad.op sound {tag}`；若后端因姿态拒绝会显示原因。 |
| 官方 13 种情绪（`robot.do <名字>`） | ❌ | 没有官方情绪列表与播放按钮，也未在动作页提供 `robot.do` 入口。 |
| 实体手柄（MFi / Xbox / PlayStation 等，GameController） | 🟡 | `GamepadManager` 接入系统手柄：双摇杆叠加、固定 A/B/X/Y 映射（站起/坐下/开始走/停止）。没有官方的完整按键重映射、校准、配对向导和全部按键功能。 |
| 完整按键重映射 / 按键配对向导 | 🟡 | 见「手柄按键」：状态读取与 JSON 配置可用，但没有官方网页的图形化拖拽改键与交互式配对流程。 |
| 网页动作录制、回放（1/3/5 次、暂停/继续、改名/删除） | ❌ | 无录制时间轴与回放入口，未接入 `pad.op motion` 相关能力。 |
| 独立「灵动」（随机小动作）与录制时的灵动 | ❌ | 未实现。舵机页的「灵动」按钮只是官方舵机页的 `servo.op idle`（舵机空闲小动作），不等同于网页动作录制页的灵动。 |

---

## 4. 舵机

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 进入页面自动 `servo.open` 接管总线；离开发 `servo.close {if_idle:true}` | ✅ | `ServosView` 在页面出现时自动尝试打开；离开时仅在后端判定空闲时交还，仍有舵机保持使能时后端保留会话（符合官方“离开不强行卸力”语义）。 |
| 真实机器人安全提示 | ✅ | 页面顶部固定显示真实机器人安全提示 Banner；另在退出、卸力、扭矩操作旁有说明。 |
| 总线/舵机状态、模拟模式提示、15 颗舵机读数 | ✅ | 展示连接状态、空闲/占用、模拟标记、分组后的 15 颗舵机角度/位置/电压/温度/扭矩等（以后端快照字段为准）。 |
| 扫描总线、全部扭矩开、停止运动、全部卸力（急停） | ✅ | `servo.op scan / torque {on:1} / stop`，以及官方 `relax` 急停（回读确认）。 |
| 每颗舵机目标位置滑杆 `servo.op goal {id, pos}` | ✅ | 15 颗舵机行内可调并发送；是否接受由后端与总线状态决定。 |
| 官方零位 / 站姿 / 坐姿 / 折叠 | ✅ | `servo.op official {key, seconds, mode:"profile", acc}`；折叠膝限位由后端处理。 |
| 保存 / 调用 / 删除姿态 | ✅ | `servo.op poses / save_pose / go_pose / delete_pose`。 |
| 舵机页「灵动」开/关 | ✅ | 官方舵机页的 `servo.op idle {on}`（不是网页动作录制页的灵动）。 |
| 新舵机编号（找舵机 0–253、选目标位置、写 ID） | ✅ | 舵机页「新舵机编号」卡片：`servo.op {op:"find"}` 找总线设备（标出 IMU 小板、已知 15 个位置与还没编号的舵机），列出缺失的标准位置，选择要改的舵机与目标位置，二次确认后发 `{op:"set_id", old, new}`（写 EEPROM）；完成后自动重新 `find` 并提示剩余位置。200 号保护、撞号/卸力锁定等由后端校验并显示原因。 |
| 原始 `servo.op` JSON 指令入口 | ✅ | 页面底部可发送任意 `servo.op` JSON。 |
| 其余高级单颗调试：中位校准、方向、P/D、限力、寄存器等 | 🟡 | 图形界面不完整，只能通过原始 `servo.op` JSON 发送，具体可用操作取决于鸭子上的后端版本。 |

---

## 5. 动作

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 执行模型库动作 / 手动动作 / 内置技能 | ✅ | 从 `GET /api/models` 读取 `actions`、`manual_actions`，并保留内置技能入口（如 `roulade`、`ground_pick`、`kick_left/right`），通过 `pad.op skill {name}` 执行；未加载的动作不可点。 |
| 更多动作（倒立 / 跳）状态、停止、P 调节 | ✅ | `GET/POST /api/more-motions`：停止回到站姿、读取状态、`{op:"kp", key, p}` 调 P（1–32）。 |
| 原始 `/api/models/op` 动作管理指令 | ✅ | 可发送 `bind / unbind / reset_bindings / action_install / action_uninstall` 等 JSON。 |
| 动作详情、参数表单、缩略图、动作导出 | 🟡 | 未移植官方动作详情页与缩略图；动作执行、装上/卸下可用，更多管理走模型库与原始 JSON。 |
| 官方情绪 13 种（难过、委屈、好奇、疑惑、点头、爽快答应、摇头、不服气、生气、调皮、兴奋、不耐烦、大笑） | ❌ | 未实现可点击的官方情绪播放列表（`robot.do <名字>`）。 |
| 网页动作录制、回放与灵动 | ❌ | 未实现（见「手柄 / 遥控」）。 |

---

## 6. 模型库

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| `GET /api/models` 读取模型库快照与能力标志 | ✅ | 展示槽位、模型文件、单动作列表、按键绑定、能力/原因与完整 JSON。 |
| 槽位恢复默认、选择模型、重命名、删除 | ✅ | `POST /api/models/op`：`restore {slot}`、`select {id, slot}`、`rename {id, name}`、`delete {id}`。 |
| 单动作装上 / 卸下 | ✅ | `action_install {id}` / `action_uninstall {id}`，长超时处理并刷新快照。 |
| 按键绑定 / 解绑 / 恢复出厂绑定 | ✅ | `bind {button, slot}`、`unbind {button}`、`reset_bindings`；也可用原始 JSON 发送。 |
| 导入模型部署包（ZIP / tar.gz / tgz）与单动作（`.onnx` / 动作包） | ✅ | 使用系统文件选择器选择文件，以**原始字节流** `POST /api/models/import?filename=...&name=...&kind=action` 上传（非 multipart）。 |
| 原始 `/api/models/op` JSON 入口 | ✅ | 页面底部保留原始指令卡片。 |
| 上传进度条 / 断点续传 | ❌ | 上传期间只显示进行中状态，没有百分比进度；受后端 64 MiB 限制。 |

---

## 7. 玩法

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 追激光 / 跟随 / 自主 / 合唱 / 东张西望等开关 | ✅ | 开关动作按官方网页一致走 `pad.op`（如 `laser_track`、`follow`、`autonomous`、`chorale_accept`、`chorale`、`idle` 等）；页面显示后端返回的可用状态。 |
| 分段设置读取 / 保存（`/api/play`） | ✅ | `GET /api/play` 获取 `sections`，按 `laser / follow / autonomous / idle / chorale / camera_ae` 分组编辑，`POST /api/play {section, values}`，显示 `changed` 与最新视图；更新中后端 409 会显示原因。 |
| 恢复默认 / 原始 `/api/play` JSON | ✅ | 页面提供默认/恢复操作与原始请求卡片（具体字段以后端 `sections` 为准）。 |
| 玩法页面完整复刻（例如相机 AE 等高级控件的专用 UI） | 🟡 | 通用分段表单覆盖后端提供的字段，但并非每个字段都有专用说明与可视化；无专用控件的字段可通过原始 `/api/play` 请求发送。 |

---

## 8. 手柄按键（`/api/pad-keys`）

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 读取当前按键配置 / 生效配置 / live 按键数据 | ✅ | `GET /api/pad-keys`，展示原始快照、`effective.config` 与手柄实时数据。 |
| 保存配置 / 清空已保存配置 / 恢复出厂 | ✅ | `POST /api/pad-keys {op:"save", config}`、`{op:"save", config:null}`、`{op:"default"}`。 |
| 按键测试（开 / 续期 / 关） | ✅ | `POST /api/pad-keys {op:"test", on}`；页面打开期间定时续期，离开发送 `test off`。 |
| 原始 `/api/pad-keys` JSON 入口 | ✅ | 页面底部原始请求卡片。 |
| 图形化拖拽改键 / 十字键与摇杆可视化编辑 | 🟡 | 未实现官方网页的拖拽交互，改为直接编辑配置 JSON 并交由后端按官方规则校验。 |

---

## 9. 传感器（摄像头 / ToF）

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 摄像头健康状态与原始 JSON | ✅ | `GET /api/camera`，展示 `power`（on / off / absent）与状态。 |
| ToF 状态、8×8 深度网格、有效统计 | ✅ | 轮询 `GET /api/tof`，显示 8×8 距离/状态网格，区分模拟数据、已关闭、没扫到等。 |
| 摄像头 / ToF 电源开关 | ✅ | `POST /api/sensors/power {kind:"camera"|"tof", on}`；失败显示后端错误。 |
| 摄像头实时画面（WebRTC，`/media-ws`） | ❌ | 仅展示健康状态与占位说明；不建立 WebRTC 连接、不播放测试源或真实画面。 |
| 自动曝光上限等调整 | 🟡 | 通过「玩法 → `camera_ae`」分段间接调整；传感器页没有专用控件。 |

---

## 10. 配网

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 读取 `state.net`（已知网络、当前 WiFi / 热点、IP 等） | ✅ | 展示在配网页与服务器设置页。 |
| 扫描 WiFi、连接 WiFi（SSID / 密码）、忘记 WiFi | ✅ | `net.op scan`、`connect {ssid, psk}`、`forget {ssid}`；连接前有确认与断线提醒。 |
| 开启 / 关闭鸭子热点 | ✅ | `net.op hotspot-up` / `hotspot-down {ssid?}`；后端先回执再在后台切换。 |
| 连 WiFi 后自动探测 `duck-xxxx(.local)` 新地址并跳转 | ❌ | 切换网络导致断开后，需要手机自行连回同一网络/热点，并在「服务器与安全」手动填写新地址重连；没有后台 `probe.svg` 探测与自动切换。 |
| 配网切换过程的全自动会话迁移 | ❌ | 同上网址切换问题；本 App 不保存多个候选地址自动尝试。 |

---

## 11. 软件更新

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 读取更新状态、候选版本、任务阶段与 native 状态 | ✅ | 轮询 `GET /api/updates`（约 2 秒）；展示网页/语音与主程序两部分。 |
| 检查更新、下载、在线更新、重新验证、安装、退回上一版 | ✅ | `POST /api/updates {op:"check"|"download"|"online" (+version)|"validate"|"install"|"rollback"}`；危险操作有确认弹窗。 |
| 主程序更新：安装、失败恢复、恢复旧配套驱动 | ✅ | `native_install` / `native_recover` / `native_restore`，需勾选“已扶稳并卸力”后带 `confirmed:true`。 |
| 离线 `.tar` 更新包上传（原始字节） | ✅ | 选择 `.tar`（1 B–160 MiB）后以原始请求体 `POST /api/updates/upload`，成功后提示重新验证/安装。 |
| 自动检查开关 `check_auto` | ❌ | 未提供该操作入口（只有手动「检查更新」）。 |
| 非 2xx 更新错误显示 | 🟡 | 仅展示后端 `error` 文本（`opError`），不展开完整错误 JSON / `code` 细节；状态里的 `error` 仍会显示。 |
| 更新进行中的连接中断与任务恢复 | 🟡 | 页面会自动轮询并在重连后恢复读取状态；但更新期间断线不能续传上传，也没有本地任务通知。 |

---

## 12. 标定、IMU 与写进主程序

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 标定预览 `calib.op {op:"preview"}` | ✅ | 「标定 / 写进主程序」页可预览要写入的中位、方向等，展示准备项与原始数据。 |
| 写进主程序 `calib.op {op:"commit"}` | ✅ | 提交前二次确认，明确提示会先卸力并重启主程序（约 20 秒）；确认后后端先回执 `started`，再通过 `commit` 事件推送进度。 |
| `commit` 进度事件（started / running / done / failed）展示 | ✅ | 页面展示 `client.commitProgress`，并保留完整事件 JSON。 |
| 写入准备项检查与阻止原因 | ✅ | 展示 `state.commit` 与 `calib.op preview` 的 `items`，未准备好时提示并显示后端拒绝原因。 |
| IMU 实时读数、health、mount、redo、diagnostic 展示 | ✅ | 展示 `client.imu` 快照与原始 JSON；**但 iOS 没有独立 `/imu` 路由，高频刷新仅为后端对非 `/imu` 页面的 0.5 秒节奏**。 |
| IMU 手动读 hold | ✅ | `imu.op {op:"hold"}`。 |
| IMU 验证并保存方向 `verify` | ✅ | 使用当前 `mount.quat` 作为 `mount_wxyz` 发 `imu.op {op:"verify", confirmed:true, mount_wxyz}`；页面提醒先在 20 秒内扶稳并按提示前倾。 |
| IMU 重做会话 `redo-start` / `redo-cancel`、粗校 `coarse-capture`、类型选择 `profile-select` | ✅ | 图形按钮调用对应 `imu.op`，含确认步骤。 |
| 完整 5 向自动采集样本 + `solve` + 导入方向流程 | ❌ | 没有自动组装 `samples` 并执行 `solve` 的完整向导；仅提供单步入口和原始 `imu.op` JSON 卡片，复杂 `solve` 需手动发送与官方一致的原始 JSON。 |
| 原始 `imu.op` JSON 入口 | ✅ | 支持任意 `imu.op`（以后端版本为准）。 |

---

## 13. 走路体检

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 读取体检视图、状态，开始 / 停止（可丢弃）录制 | ✅ | `check.op view/status/start/stop {discard}`。 |
| 固定指令走（drive_start / drive_stop / drive_hb） | ✅ | 页面可在体检中发固定走路指令并定时心跳，离开或停止时发送 `drive_stop`。 |
| 查看体检报告：摘要、身体姿态、左右对比、15 关节逐项、完整 JSON | ✅ | 以分段字段与原始 JSON 展示，可复制。 |
| 记录管理：查看、编辑备注/落点、导出、删除 | ✅ | `check.op get/edit/export/delete`；导出数据在页内展示并可复制。 |
| 官方完整图表、步态拆解图、多段对比图 | 🟡 | 精简版文字/JSON 报告，没有官方网页的图形化图表与多段曲线对比。 |

---

## 14. 调参

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 调参状态、指标、模型槽位只读展示 | ✅ | 读取 `state.tune`（WS `tune` 快照）并展示；后端当前 `cap.can_edit` 为 false。 |
| 鸭子重量读取 / 保存 `tune.op body` / `save_body` | ✅ | 表单保存重量等到 Studio，供 `/api/profile` 导出，不改鸭子配置。 |
| 可视化修改调参/手感参数 | ❌ | 不提供；与官方当前后端限制一致（`cap.can_edit=false` 时官方网页也为只读）。若后端未来开放，本 App 需要更新。 |
| 完整 `tune` 快照查看 | ✅ | 页面底部可展开原始快照。 |

---

## 15. AI 与语音

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 未设置网页密码时 AI 接口返回 403 `password_required` 的提示 | ✅ | 未设置网页密码时隐藏 AI 对话面板并提示先设置密码（`/api/ai` 的后端前置条件）。麦克风与语音蓝牙面板仍会尝试直连后端；官方这些路由只校验登录与 CSRF，是否可用以鸭子后端实际版本与 root 小助手为准。 |
| AI 连接管理：读取、保存、设为默认、删除 | ✅ | `GET /api/ai`；`POST /api/ai`：`save {connection}`、`select {id}`、`delete {id}`；API Key 不回显。 |
| 测试 AI 连接（带 `id/revision` 防过期） | ✅ | `test {id, revision}`。 |
| AI 文字试聊（带近期上下文，`allow_camera:false`） | ✅ | `chat {id, revision, allow_camera:false, messages}`；本地保留最近 10 行对话，不持久化；`revision` 过期（`stale`）会清空对话并刷新。 |
| AI 摄像头画面（`allow_camera:true` 与 `camera_image`） | ❌ | 固定 `allow_camera:false`；即使后端返回 `camera_image` 也不会渲染图像，只显示文字回复。 |
| AI 动作工具与工具开关 UI | ❌ | 未提供动作工具配置界面；聊天返回的 `action.error` 仅以文字警告显示。 |
| TTS 语音回复设置：`tts_get / tts_save / tts_test / tts_preview / tts_stop`、自动朗读、鸭子/浏览器试听 | ❌ | 完全未接入；没有音色选择、试听播放器或自动朗读开关。 |
| 麦克风输入源状态与切换 | ✅ | `GET/POST /api/microphone`，`POST {source}`（严格键集合，源以后端为准）。 |
| 麦克风自测 `start / stop / keepalive` | ✅ | `POST /api/microphone-test`；页面打开且检测到自测进行中时每秒发送 `keepalive`，离开页面不会自动停止，需手动停止；不播放提示音。 |
| 语音蓝牙管理：扫描、停止扫描、配对、连接、断开、忘记、重启 | ✅ | `GET/POST /api/voice-bluetooth`，`{action, address?}`；地址格式 `AA:BB:CC:DD:EE:FF`；状态轮询展示。 |
| 蓝牙录音组件安装 | ✅ | `POST /api/voice-components {action:"install"}`，后台安装并轮询状态。 |
| 官方完整语音配对向导、实时电平/试听反馈、语音交互闭环 | 🟡 | 页面提供手动操作与状态刷新，但没有官方完整向导、试听反馈与 TTS 闭环；整页标注 partial。 |

---

## 16. SSH 远程登录

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 查看 SSH 状态（密码登录、服务活跃、公钥列表、用户） | ✅ | `POST /api/ssh {action:"status"}`。 |
| 打开 / 关闭 SSH 密码登录（8–64 位，两次一致） | ✅ | `{action:"on", password, confirm}` / `{action:"off"}`；要求已设网页密码，缺 root 小助手时显示 503 原因。 |
| 添加 / 删除公钥 | ✅ | `add_key {key}`（返回 `added/fp/ssh`）、`remove_key {fp}`（返回 `removed/ssh`）。 |
| 复制 SSH 连接命令与安全提示 | ✅ | 显示用户/主机/端口与连接命令（不含密码），仅在服务活跃且有登录方式时提供复制。 |

---

## 17. 电池

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 展示电量估算、电压、模式与警告（黄/红线、负载线） | ✅ | 读取 `state.battery`；页面明确说明为估算、误差约 ±15%、只提醒不会自动停机。 |
| 电池设置读取 / 保存（预设、提醒线、红线、负载线、校准偏移） | ✅ | `battery.op get` / `set {values}`；含合法范围校验与恢复默认。 |
| 用万用表读数自动算校准 | ✅ | `battery.op calibrate {measured_v}` 得到偏移，确认后 `set {values:{cal_offset_v}}`；含事故/范围提示。 |
| 原始 `battery.op` JSON 入口 | ✅ | 页面底部原始指令卡片。 |

---

## 18. 日志、诊断与档案

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 实时日志推送 `log` 消息 | ✅ | WS `log.entry` 去重合并，保留最近 800 条。 |
| 历史日志回补 `/api/logs?limit=` | ✅ | 页面加载/刷新时请求 `/api/logs?limit=300` 合并回补。 |
| 日志筛选、暂停滚动、清空本地 | ✅ | 搜索、级别/分类筛选、暂停与清空；清空只影响 iOS 本地显示，不删鸭子日志。 |
| 导出诊断包 ZIP 并分享 | ✅ | `GET /api/diag` 下载到临时目录，用系统分享面板导出。 |
| 导出鸭子档案 JSON 并分享 | ✅ | `GET /api/profile` 下载并分享；后端未开调参卡时返回 404 并显示错误。 |
| 诊断页可见性心跳 `diagnostics_visible` | ✅ | 进入页面发 `visible:true` + `route:"/"` + `diagnostics_visible:true`；离开恢复原路由和 false，让后端打开诊断模式快照与 IMU 实时推送。 |

---

## 19. 服务器与安全 / 维护

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 修改服务器地址、保存并重连 | ✅ | 保存后重新走 `/api/session` 与 WebSocket 连接。 |
| 网页登录密码设置 / 修改 / 清除 | ✅ | 见第 1 节；设置/清除后刷新会话信息。 |
| 官方维护备份导出 | ✅ | `GET /api/maintenance` 下载备份 ZIP 并分享；空/超大（>16 MB）等后端错误会显示。 |
| 恢复备份：预览与执行 | ✅ | 选择备份文件转 base64 发 `preview`；再发 `restore {op, archive, confirmed:true, password, request_id}`，并用 `GET /api/maintenance?restore=<id>` 轮询到 `completed` / `failed`。 |
| 安全关机 | ✅ | `POST /api/maintenance {op:"shutdown", confirmed:true}`，二次确认并提醒卸力、等待至少 20 秒。 |
| 更新或 IMU 标定中拒绝维护操作 | ✅ | 依赖后端 blocker；被拒绝时直接显示后端返回的错误原因。 |

---

## 20. 官方其他入口

| 官方能力 | 状态 | iOS 实现与说明 |
|---|---|---|
| 手机说话 `/m`、板载 ASR `/api/asr` | ❌ | 未实现手机录音页、上传识别与离线 `/m` 页面桥接。 |
| 本地 CA `/ca.crt` 安装引导 | ❌ | 未内置 CA 下载/安装向导；如使用官方自签 HTTPS，需用户在系统设置中自行安装并信任证书。 |
| `/media-ws` WebRTC 信令代理 | ❌ | 仅存在于官方服务端；iOS 未使用。 |
| `/healthz`、`/model/meshes.bin` | ✅ / — | `/healthz` 可用于排障但 App 不调用；3D 模型资源已本地打包，不下载 `/model/meshes.bin`。 |
| 官方网页完整布局、图表与拖拽交互的复刻 | 🟡 | iOS 使用原生 SwiftUI 的 5 Tab +「更多」聚合页面重新组织；功能入口齐全度见上，视觉和交互并非逐像素复刻。多语言另见第 1 节（支持简体中文 / English）。 |

---

## 快速汇总

### 已实现（✅）

登录/会话/密码、服务器地址、局域网扫描发现 Studio、WS 握手与心跳、总览 3D（内置官方模型 + 从 Studio 同步模型）与仪表、总览快捷操作与上手清单标记、虚拟摇杆与基础手柄操作、舵机页（含安全提示、接管/交还、目标位滑块、官方姿势、姿态保存、新舵机编号、卸力）、模型库大部分管理、模型/动作导入、玩法开关与分段、手柄按键状态与 JSON 保存/测试、传感器状态/ToF 网格/电源开关、配网扫描连接忘记热点、软件更新主流程与离线包上传、标定预览与 commit、IMU 单步操作与原始入口、走路体检精简报告、调参只读与重量、AI 连接管理与文字试聊、麦克风输入源/自测、语音蓝牙管理、SSH 管理、电池、日志诊断导出、备份恢复关机。

### 部分实现（🟡）

总览上手清单无逐步「去做」直达；物理手柄固定按键映射与无完整重映射/校准；舵机高级调试仅原始 `servo.op`；动作详情/参数表单；模型上传无进度；玩法高级控件的专用 UI；按键可视化拖拽改键（仅 JSON 编辑）；配网后不能自动切换新地址；软件更新 `check_auto` 缺失且错误只显示文本；IMU 无完整 5 向自动 `solve` 流程且无独立 `/imu` 路由；走路体检无官方完整图表；AI/语音整体（无 TTS、AI 摄像头画面、动作工具与完整配对向导）；官方网页像素级布局与图表/拖拽交互复刻。

### 未实现（❌）

**WebRTC 摄像头实时画面（`/media-ws`）、TTS 设置/试听（`tts_*` ops）、AI 摄像头取帧与动作工具、官方动作录制/回放/网页灵动、官方 13 种情绪（`robot.do`）、手机 `/m` 说话 ASR 与 `/api/asr`、自动发现新地址、`/ca.crt` 安装引导、俄语（Русский）、完整 GUI 调参（后端当前只读）。**
