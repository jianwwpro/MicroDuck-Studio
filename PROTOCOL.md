# 协议摘要：MicroDuck Studio `/ws` 与 `/api/*`

本文档记录本 iOS 客户端实际使用、并对齐官方 `software/studio` 后端的协议细节，供联调、排障和后续补全功能参考。实现以官方 `software_studio_studio_app.py`、`auth.py`、`updates.py`、`models.py`、`web/settings-ai.js`、`web/settings-tts.js`、`web/maintenance.js`、`official-studio-README.md` 等为参考；**字段最终以鸭子上的实际后端版本为准**。

- 默认服务器：`http://10.42.0.1:8000`（也支持 `http://<局域网 IP>:8000`、`http://<host>.local:8000` 与 `https://`）。
- HTTP 请求体、WebSocket 文本帧均为 UTF-8 JSON。
- iOS 实现位置：`MicroDuckStudio/Core/StudioClient.swift`，HTTP 封装在 `get/post/upload/download`，WebSocket 封装在 `cmd/padOp/servoOp/...`。

---

## 1. 认证、来源校验与通用约定

### 1.1 会话与 Cookie

- 后端使用名为 `studio_session` 的 HttpOnly、SameSite=Lax Cookie。
- 未设置网页密码时，`/api/session` 会直接给出可用的开放会话（后端内部仍生成 CSRF token）。
- 设置网页密码后：
  - `POST /api/login {password, remember?}` 成功返回 `200 {"ok":true}` 并 `Set-Cookie`；`remember` 为真约 30 天，否则空闲约 12 小时过期。
  - 登录失败返回 `401 {"ok":false,"error":"...","wait":秒数?}`；后端按来源 IP 退避。
  - 登录成功后 iOS 会再次请求 `/api/session` 获取 `csrf`、`duck`、`version`。
- 会话失效或未登录时，受保护接口返回 `401`；iOS 收到后清除本地会话并回到登录页。

### 1.2 Origin 与 CSRF

- 后端通过 Host / Origin 校验防御 DNS 重绑定与跨站请求；客户端请求必须与服务器地址同源。
- iOS 对所有 HTTP 请求都带 `Origin = scheme://host[:port]`。
- 写操作（POST）以及部分严格校验的读取接口要求 `X-CSRF` 等于 `/api/session` 返回的 `csrf`。iOS 在拿到会话后，对 `get/post/upload/download` 统一附带 `X-CSRF`（登录前的 `/api/session`、`/api/login` 除外）。
- 请求来源不符或 CSRF 不匹配通常返回 `403`。响应体多为 `{ok:false,error:"..."}`，部分端点附带 `code`。

### 1.3 常见状态码与错误形状

不同模块的错误响应不完全统一，iOS 的 `APIResponse` 会同时解析 `error`、`reason`、`code`、`status`：

| 状态 | 常见含义 |
|---|---|
| `400` | 参数/JSON 格式/字段不合法 |
| `401` | 未登录或会话过期 |
| `403` | 来源/CSRF 校验失败；或未设置网页密码使用 AI/SSH 等（`code:"password_required"`） |
| `404` | 该模式/服务未开启（如台架模式没有调参卡的 `/api/profile`） |
| `409` | 软件更新/IMU 标定/手柄映射等阻塞中，或传感器开关失败 |
| `413` | 请求体过大（如模型包 > 64 MiB、更新包 > 160 MiB、小型语音请求 > 1 KiB） |
| `503` | 所需后端组件未开启、root 小助手缺失或服务不可用 |

---

## 2. HTTP API

### 2.1 端点总览

| 方法 | 路径 | 认证 | 用途 |
|---|---|---|---|
| GET | `/healthz` | 无 | 健康检查与版本 |
| GET | `/api/session` | Cookie 可选 | 检查/获取当前会话与 CSRF |
| POST | `/api/login` | 无（校验 Origin） | 密码登录 |
| POST | `/api/logout` | Cookie + CSRF | 退出当前会话 |
| POST | `/api/password` | Cookie + CSRF | 设置/清除网页密码 |
| GET | `/api/logs?limit=1..500` | 登录 | 历史日志回补 |
| GET | `/api/diag` | 登录 | 诊断包 ZIP |
| GET | `/api/profile` | 登录 | 鸭子档案 JSON |
| GET | `/api/camera` | 登录 | 摄像头健康状态 |
| GET | `/api/tof` | 登录 | ToF 状态 |
| POST | `/api/sensors/power` | 登录 + Origin + CSRF | 摄像头 / ToF 电源开关 |
| GET, POST | `/api/more-motions` | GET 登录；POST + Origin + CSRF | 倒立/跳状态、停止、P 调节 |
| GET, POST | `/api/play` | 同上 | 玩法分段读取与保存 |
| GET, POST | `/api/pad-keys` | 同上 | 手柄按键配置与测试 |
| GET | `/api/models` | 登录 | 模型库视图 |
| POST | `/api/models/op` | 登录 + Origin + CSRF | 模型库操作 |
| POST | `/api/models/import` | 登录 + Origin + CSRF | 原始字节导入模型/动作包 |
| GET, POST | `/api/updates` | 登录（写操作校验来源/CSRF） | 网页/语音与主程序更新状态/操作 |
| POST | `/api/updates/upload` | 同 `/api/updates` | 原始字节上传离线更新 `.tar` |
| GET, POST | `/api/ai` | 网页密码 + 登录（POST + Origin + CSRF） | AI 连接、测试、试聊（TTS 未接入） |
| GET, POST | `/api/microphone` | 登录 + Origin/CSRF 校验 | 麦克风输入源状态/切换 |
| GET, POST | `/api/microphone-test` | 同上 | 麦克风自测 |
| GET, POST | `/api/voice-bluetooth` | 同上 | 语音蓝牙耳机管理 |
| POST | `/api/voice-components` | 同上 | 安装蓝牙录音组件 |
| POST | `/api/ssh` | 登录 + Origin + CSRF | SSH 状态与管理 |
| GET, POST | `/api/maintenance` | 登录 + Origin/CSRF（写操作） | 备份导出、预览、恢复、轮询、关机 |
| GET | `/model/model.json`、`/model/meshes.bin` | 静态资源（iOS 下载时附带 Cookie/Origin/CSRF） | 官方 3D 鸭子模型清单与量化网格；用于从 Studio 同步模型 |

未在 iOS 中使用的官方端点见第 5 节。

---

### 2.2 会话、密码与健康检查

#### `GET /healthz`（无需登录）

```json
{"ok": true, "version": "0.1.0-dev", "suite_version": "…或null", "runtime_root": "/…"}
```

#### `GET /api/session`

- 有效会话：`200 {"ok":true,"csrf":"…","duck":{…},"version":"…"}`
- 未登录：`401 {"ok":false,"has_password":true|false}`

#### `POST /api/login`

请求：

```json
{"password": "网页登录密码", "remember": true}
```

- 成功：`200 {"ok":true}` + `Set-Cookie: studio_session=…`
- 失败：`401 {"ok":false,"error":"…","wait":秒数}`
- 来源不对：`403 {"ok":false,"error":"请求来源不对"}`

#### `POST /api/logout`

有有效会话且来源/CSRF 正确时注销该会话；响应总为 `{"ok":true}` 并删除 Cookie。iOS 随后清空本地会话与连接。

#### `POST /api/password`

请求（`action` 为 `set` 或 `clear`）：

```json
{"action": "set", "password": "至少6位", "confirm": "再次输入"}
```

```json
{"action": "clear"}
```

- `set`：两次一致且至少 6 位；返回 `{"ok":true,"has_password":true}`。若之前没有密码，后端会为新会话下发 Cookie；iOS 随后重新读取 `/api/session`。
- `clear`：返回 `{"ok":true,"has_password":false}` 并删除 Cookie；清掉后所有设备回到无密码模式，AI / SSH 等能力因缺少网页密码而不可用，直到重新设置。
- 错误：`400`（密码太短/两次不一致/不认识的操作）、`403`（CSRF/来源）、`401`（未登录）。

---

### 2.3 日志、诊断与档案

#### `GET /api/logs?limit=N`

- `limit` 限制在 1–500（默认 200；iOS 回补请求 `limit=300`）。
- 成功：`{"ok":true,"items":[日志条目…]}`
- `limit` 非数字：`400`。

#### `GET /api/diag`

- 返回 `application/zip`，`Content-Disposition` 文件名形如 `studio-diag-YYYYMMDD-HHMMSS.zip`。
- 内容包含最近日志、状态快照、版本与系统信息等；可能含敏感配置，请只分享给可信对象。
- iOS 下载到临时目录后通过系统分享面板导出。

#### `GET /api/profile`

- 返回 `application/json`，文件名 `duck-profile-YYYYMMDD-HHMMSS.json`。
- 若后端未开启调参卡：`404 {"ok":false,"error":"这只鸭子没开调参卡的后端"}`。

---

### 2.4 模型库

#### `GET /api/models`

成功返回：

```json
{"ok": true, "data": {"capabilities": {...}, "slots": [...], "models": [...], "actions": [...], "manual_actions": [...], ...}}
```

iOS 读取的视图字段包括：`capabilities`（`select/rename/delete/import` 及 `reason`/`import_reason`）、`slots`、`models`、`actions`、`manual_actions`、`loaded_skills`、`skill_durations`、`bindings`、`action_limit` 等；完整结构以实际后端为准。台架模式下可能返回 `503`。

#### `POST /api/models/op`

请求体上限 32 KiB；整体必须是 JSON 对象（`MODEL_OP_LIMIT = 32768`）。iOS 使用过的操作：

```json
{"op": "rename", "id": "模型ID", "name": "新名字"}
{"op": "select", "id": "模型ID", "slot": "槽位"}
{"op": "restore", "slot": "槽位"}
{"op": "delete", "id": "模型ID"}
{"op": "bind", "button": "按钮名", "slot": "槽位"}
{"op": "unbind", "button": "按钮名"}
{"op": "reset_bindings"}
{"op": "action_install", "id": "动作ID"}
{"op": "action_uninstall", "id": "动作ID"}
```

- 成功：`{"ok":true,"data": 最新模型库视图}`。
- 更新进行中或手柄映射中返回 `409`。
- iOS 在「模型库」和「动作」页提供原始 `/api/models/op` JSON 入口。

#### `POST /api/models/import`（原始字节，不是 multipart）

查询参数：

- `filename`：必填，用于判定格式，最长 200，不得包含 `/ \ : NUL`。
- `name`：可选，最多 80 字符。
- `kind`：可省略（模型部署包）或 `action`（单动作导入）。

允许后缀：

- 模型部署包：`.zip`、`.tar.gz`、`.tgz`
- `kind=action`：上述压缩包或 `.onnx`

请求体为文件原始字节；`Content-Length` 不得大于 64 MiB（`MODEL_UPLOAD_LIMIT = 64 * 1024 * 1024`），空文件返回 `400`；超限 `413`。iOS 使用 `client.upload(path: "/api/models/import", queryItems: [...], data: ...)`，Content-Type 为 `application/octet-stream`。

成功：`{"ok":true,"data": 最新视图}`。

---

### 2.5 玩法、更多动作与手柄按键

#### `/api/more-motions`

- `GET`：`{"ok":true,"data": 视图}`（台架模式 `503`）。
- `POST {op:"stop"}`：停止倒立/跳并回站姿；不排队，更新中也可用。成功 `{"ok":true,"data": 视图}`；失败 `502` 带 `error`。
- `POST {op:"kp", key, p}`：`p` 为 1–32 的数字或 `null`；更新中 `409`；成功 `{"ok":true,"data": 视图}`。

#### `/api/play`

- `GET`：`{"ok":true,"data": {"sections": {...}, ...}}`。
- `POST {"section": "laser|follow|autonomous|idle|chorale|camera_ae", "values": {...}}`：交给后端改主程序配置。成功 `{"ok":true,"data": 最新视图, "changed": ...}`；更新中或未准备好 `409`；台架模式 `503`。

#### `/api/pad-keys`

- `GET`：`{"ok":true,"data": 视图}`（含当前配置、`effective.config` 与 live 信息）。
- `POST {"op":"test","on":true|false}`：开始/续期/停止按键测试；返回 `{"ok":true,"data": ...}`。
- `POST {"op":"save","config": {...}}`：保存配置；`config: null` 删除已保存配置并回到默认。
- `POST {"op":"default"}`：恢复出厂配置。
- 成功返回 `{"ok":true,"data": 视图, "applied": ...}`；`save/default` 在软件更新进行中返回 `409`；格式错误等由后端返回相应 4xx。

---

### 2.6 传感器

#### `GET /api/camera`、`GET /api/tof`

- 成功：`{"ok":true,"data": {..., "power": "on"|"off"|"absent"}}`。
- 摄像头成功时可能带 `auto` 字段。
- 未登录 `401`；后端未开启传感器页面 `503`；读取失败 `503 {"ok":false,"error":"暂时无法读取…状态…"}`。

#### `POST /api/sensors/power`

```json
{"kind": "camera" | "tof", "on": true}
```

成功 `200`，由后端返回 `{ok:true,...}`；开关失败时 `409`。`kind` 或 `on` 类型不对返回 `400`。

---

### 2.7 软件更新

#### `GET /api/updates`

返回更新状态快照（`Cache-Control: no-store`），含 `installed`、`source_state`、`online_update`、`available`、`candidate`、`catalog`、`downloaded`、`staged`、`ready`、`can_rollback`、`busy`、`job`、`error` 与 `native` 等；iOS 每约 2 秒轮询。错误时返回 `{ok:false,code,error}`（HTTP 4xx/5xx）。

#### `POST /api/updates`

iOS 严格按以下形状发送（官方后端只接受这些字段组合）：

| 操作 | 请求体 |
|---|---|
| 检查更新 | `{"op":"check"}` |
| 自动检查开关 | `{"op":"check_auto"}`（iOS 未提供 UI） |
| 下载 | `{"op":"download"}` |
| 在线更新 | `{"op":"online","version":"x.y.z"}` |
| 重新验证 | `{"op":"validate"}` |
| 安装已验证包 | `{"op":"install"}` |
| 回退网页/语音 | `{"op":"rollback"}` |
| 主程序安装 | `{"op":"native_install","confirmed":true}` |
| 主程序失败恢复 | `{"op":"native_recover","confirmed":true}` |
| 恢复旧配套驱动 | `{"op":"native_restore","confirmed":true}` |

错误响应含 `ok:false`、`code`、`error`。iOS 当前只把 `error` 文本显示在 `opError`，不展开完整错误 JSON。更新安装中，后端只放行急停/停止等少数安全命令，其余 `/ws` 命令会回 `{ok:false, reason:"软件更新正在进行…"}`。

#### `POST /api/updates/upload`

- 原始字节流，不是 multipart；iOS 上传 `.tar` 离线更新包，要求 1 B–160 MiB（`MAX_UPLOAD = 160 * 1024 * 1024`）。
- 请求头带 `Content-Length`；iOS 使用 `application/octet-stream`。
- 成功返回包含 `ok:true` 的最新状态字段；失败见 `/api/updates` 错误格式。

---

### 2.8 AI 与语音

#### `/api/ai`

- 未设置网页密码：`403 {"ok":false,"code":"password_required","error":"请先在设置中配置网页密码，再使用 AI 连接"}`。
- 未登录：`401 {"ok":false,"code":"unauthorized","error":"请先登录"}`。
- POST 来源/CSRF 不对：`403 {"ok":false,"code":"csrf",...}`。
- 请求体上限 64 KiB；成功均为 `{"ok":true, ...AI 视图/结果}`。

iOS 已接入的操作：

```json
{"op":"save","connection":{
  "id":"可省略，编辑时带",
  "name":"…","provider":"doubao_ark|openai_compatible|…",
  "base_url":"…","model":"…",
  "api_key":"新 Key 或空串","clear_key":false,
  "auth_mode":"bearer|…"
}}
```

```json
{"op":"select","id":"连接ID"}
{"op":"delete","id":"连接ID"}
```

```json
{"op":"test","id":"连接ID","revision": 修订号}
```

返回含 `id/revision/text`（可能还带 `speech/action/camera_image` 字段）。iOS 校验返回的 `id` 与 `revision` 是否仍是当前值，否则提示连接已在别处更新。

```json
{"op":"chat","id":"连接ID","revision": 修订号,"allow_camera":false,
 "messages":[{"role":"user","content":"…"}, ...]}
```

- iOS 保留最近 8 条历史 + 当前用户输入（对话在本地保留最近 10 行，不持久化）。
- `allow_camera` 固定为 `false`；不发送摄像头画面，也不显示 `camera_image`。
- 成功后读取 `text`、`camera_image`、`speech.error`、`action.error`；若返回的 `id` 不一致、或后端报 `code:"stale"`，会清空当前对话并重新加载。
- `GET /api/ai` 返回 AI 设置视图（`connections`、`current_id` 等，字段以后端为准）。

**官方 TTS 操作（本 iOS 版未接入）**：`tts_get`、`tts_save`、`tts_test`、`tts_preview`、`tts_stop`；以及自动朗读、音色选择、鸭子/浏览器试听。字段与具体请求体以官方 `web/settings-tts.js` 和实际后端为准（它们同样位于 `/api/ai`，受网页密码与登录校验保护）。

> 说明：官方代码中 `/api/microphone`、`/api/microphone-test`、`/api/voice-bluetooth`、`/api/voice-components` 只通过 `voice_access` 校验登录、CSRF 与来源，并不直接判断是否设置了网页密码；这些能力能否工作主要取决于鸭子上的音频/蓝牙组件与 root 小助手。iOS 在收到 403 时会提示检查登录与请求校验，并以后端实际返回的错误为准。

#### `/api/microphone`

- `GET`：返回 `{"ok":true,"data": 状态}`；iOS 读取 `microphone_source`、`capture_state`、`warning`、`self_test`、`listening`、`level` 等。
- `POST`：请求体必须是严格的 `{"source": "…"}`，不能有多余键；`source` 必须在后端允许的来源集合内。返回 `{"ok":true,"data": 最新状态}`。
- 该路由对读写均校验登录、CSRF 与来源；请求体上限约 1 KiB（过大 `413`），JSON/字段错误 `400`，后端不可用 `503`。

#### `/api/microphone-test`

- `GET`：返回 `{"ok":true,"data": 自测状态}`。
- `POST`：严格 `{"action":"start"|"stop"|"keepalive"}`；`start`/`keepalive` 在软件更新进行中会被拒绝。返回 `{"ok":true,"data": 状态}`。
- iOS 在页面打开且检测到自测进行中时每秒发送 `keepalive`，但离开页面不自动 `stop`，需用户手动停止。不播放提示音。

#### `/api/voice-bluetooth`

- `GET`：返回 `{"ok":true,"data": 视图}`。
- `POST` 允许的 action 与严格键集合：
  - 无 `address`：`scan`、`stop-scan`、`reboot`
  - 必须有 `address`：`pair`、`connect`、`disconnect`、`forget`；地址须匹配 `(?:[0-9A-F]{2}:){5}[0-9A-F]{2}`（iOS 自动转大写）
- 非法 action/额外键/地址格式错误：`400`；过大 `413`；后端错误 `503`。返回 `{"ok":true,"data": 最新视图}`。`scan`、`pair`、`connect` 等可能耗时较长。

#### `/api/voice-components`

- `POST {"action":"install"}`（严格键集合）；后台安装蓝牙录音组件并立即返回；iOS 随后通过 `/api/voice-bluetooth` 的状态轮询查看进度。

---

### 2.9 SSH

#### `POST /api/ssh`

请求体 `{action, ...}`：

| action | 额外字段 | 说明 |
|---|---|---|
| `status` | 无 | 查询 SSH 状态 |
| `on` | `password`（8–64 位）、`confirm`（一致） | 打开密码登录；要求已设网页密码 |
| `off` | 无 | 关闭密码登录 |
| `add_key` | `key` | 登记公钥；要求已设网页密码 |
| `remove_key` | `fp` | 按指纹删除公钥 |

成功响应：

```json
{"ok":true,"ssh":{"password_login":true,"ssh_active":true,"keys":1,"key_list":[…],"user":"radxa"}}
```

- `add_key` 额外返回 `added`、`fp`；`remove_key` 额外返回 `removed`。
- `on`/`add_key` 未设置网页密码：`403`；未装 root 小助手：`503`；密码/公钥/SSH 服务错误：`400` 或 `502`。
- iOS 生成并展示 SSH 连接命令，但不包含或回显系统密码。

---

### 2.10 维护（备份 / 恢复 / 关机）

#### `GET /api/maintenance`

返回备份 ZIP（`Content-Disposition` 附件）；iOS 通过 `client.download` 获取并分享。备份大小上限约 16 MB；过大时后端拒绝并返回错误。

#### `POST /api/maintenance`

- 预览备份：

```json
{"op":"preview","archive":"<ZIP 文件 base64>"}
```

- 恢复备份：

```json
{"op":"restore","archive":"<ZIP 文件 base64>","confirmed":true,
 "password":"当前网页密码","request_id":"32位十六进制"}
```

- 安全关机：

```json
{"op":"shutdown","confirmed":true}
```

#### `GET /api/maintenance?restore=<id>`

恢复是异步的，iOS 用 `request_id` 轮询；响应包含 `id`、`phase`（`completed` / `failed`）、`restored`、`backup`、`error` 等字段。

- 软件更新或 IMU 标定进行中时，恢复/关机等操作会被后端以 blocker 拒绝，iOS 直接显示后端错误原因。
- 恢复期间连接可能断开；关机后需等待至少 20 秒并确认系统停止再断电。

---

### 2.11 3D 模型资源与局域网扫描

#### `GET /model/model.json`、`GET /model/meshes.bin`

- 官方 Studio 的网页静态目录 `web/model/`（`model.json` 由静态文件服务提供，`meshes.bin` 有专用路由）包含与网页 3D 视图相同的模型数据：`model.json` 描述 16 个刚体、15 个关节与 28 个网格的偏移/数量/包围盒，`meshes.bin` 是 int16 量化的顶点与索引。
- iOS 默认使用随 App 打包的同一份官方模型；在总览「这台鸭子」点「从 Studio 同步模型」时：
  1. 通过 `client.download` 请求 `/model/model.json`；
  2. 校验 JSON 含非空 `bodies` 和 `meshes`；
  3. 请求 `/model/meshes.bin`，要求大小超过 1 KiB；
  4. 写入 `Application Support/MicroDuckStudio/ModelCache/`（先写 `meshes.bin` 再写 `model.json`），递增 `modelRevision` 触发 `Duck3DView` 重载。若同步的缓存模型无法构建，会回退到内置模型；「恢复内置模型」会删除该缓存目录。
- 这份资源只影响 3D 显示，不包含动作缩略图。

#### 局域网扫描（客户端本地探测，不新增服务端 API）

- iOS 在用户点击「扫描当前局域网」时列出 `en*`（Wi-Fi/Ethernet）接口的 IPv4 与掩码，按本机所在 /24 生成 1–254 地址（最多两个网段、最多 512 个地址，跳过本机地址和链路本地地址）。
- 以约 32 并发对每个地址请求 `GET http://<ip>:8000/healthz`（超时约 1.2 秒），仅当返回 `200`、`ok == true` 且带 `suite_version` 或 `runtime_root` 含 `microduck` 时认定为 Microduck Studio，显示为 `http://<ip>:8000`。
- 点击结果只是填入/选中服务器地址，登录页随后按正常流程请求 `/api/session`；不会自动发送登录密码，也不需要任何写操作。
- 该扫描只覆盖当前 /24，不跨网段、不依赖 mDNS/Bonjour，也不会在配网切换 WiFi 后自动追踪新地址。

---

## 3. WebSocket `/ws`

### 3.1 连接与握手

- URL：`ws://<host>/ws` 或 `wss://<host>/ws`（由服务器地址转换）。
- 请求头：`Origin: scheme://host[:port]`（同源）、`Cookie: studio_session=…`。
- 官方服务端握手顺序：
  1. **Origin / Host 不合法** → 不 `accept`，直接以关闭码 **4403** 结束握手。
  2. **没有有效会话** → 先 `accept`，再以关闭码 **4401** 关闭（让浏览器/客户端能识别“需重新登录”，而不是只看到 1006）。
  3. 有效会话 → `accept`，进入消息循环并发送 `hello`。
- 服务端每 5 秒检查会话是否过期（只检查不续期）；过期以 **4401** 关闭。
- 客户端超过 **30 秒**没有任何消息（心跳）时，服务端以 **4408** 关闭（背景音乐原生 pong 保活是官方特例，iOS 未使用）。

iOS 对关闭码的处理：

- `4401`：清除本地会话，回到登录页。
- `4403` / `4408` / 其它网络断开：标记断线，按 1–8 秒指数退避重连；重连前会先 `GET /api/session` 确认登录状态。

### 3.2 心跳（页面 → Studio）

客户端连接建立后每秒发送一次，并在切 Tab、进入/离开手柄页、进入/离开日志诊断页、前后台切换时立即补发：

```json
{"t":"hb","seq":17,"visible":true,"route":"/","pad_visible":false,"diagnostics_visible":false}
```

| 字段 | 类型 | 含义 |
|---|---|---|
| `seq` | 数字 | 递增序号（iOS 从 1 开始） |
| `visible` | bool | App 是否在前台且可见 |
| `route` | string | 当前页面路由：`/`、`/pad`、`/servos`、`/actions`、`/settings`；iOS **没有** `/imu` |
| `pad_visible` | bool | 手柄遥控区域是否在屏幕上（iOS 仅手柄 Tab 为 true） |
| `diagnostics_visible` | bool | 日志诊断页是否打开；离线脚本/旧客户端可能不带此字段，服务端按 `true` 才生效 |

心跳行为：

- 超过 **5 秒**没有心跳：服务端先把该连接当作不可见（停止 10 Hz 状态推送等）。
- 超过 **30 秒**：服务端以 4408 关闭。
- 不可见时，服务端每秒发送 `{"t":"hb"}`；iOS 收到后会立即回发一次完整心跳（应对后台定时器节流）。

**诊断模式**：进入「日志与诊断」页时，iOS 把心跳中的 `route` 设为 `"/"` 并置 `diagnostics_visible:true`。后端 `overview_diagnostics_active` 的条件是：`visible && diagnostics_visible && route in ("/","/pad")` 且最近 5 秒内有心跳；此时会推送诊断舵机快照并让 IMU 以页面级节奏（约 10 Hz）推送。离开诊断页后恢复原路由并置 `diagnostics_visible:false`。

### 3.3 服务端推送与节奏

服务端 → 客户端消息均带 `t` 字段：

| `t` | 形状 / 用途 |
|---|---|
| `hello` | `{"t":"hello","version":"…","duck":{…}}` 连接后的第一条消息 |
| `state` | 汇总状态快照；可见时 10 Hz。不可见时不推，仅 1 Hz 发 `{"t":"hb"}` |
| `servo` | 舵机只读或总线完整快照 |
| `imu` | IMU 快照（`ready/valid/gravity/accel/gyro/quaternion/mount/health/redo/coarse_sampling/...`） |
| `tune` | 调参卡快照 |
| `pad` | 手柄/遥控与运动状态快照 |
| `log` | `{"t":"log","entry":{…}}` 新的日志条目 |
| `result` | 命令回执（见 3.5） |
| `commit` | 标定写入进度（见 3.5） |
| `hb` | 不可见时的每秒轻量心跳 |

推送细节：

- **`state` 省略优化**：`onboarding` 未变化时，服务端可在非整秒帧省略该字段并带 `"onboarding_same": true`；iOS 会沿用上次缓存的 `onboarding`，整秒仍会收到完整内容。
- **舵机快照**：当 `route == "/servos"`、诊断激活，或舵机总线处于 `open`/`opening` 且 `route` 不在 `("/","/pad")` 时推送；接管总线时送完整 `servo.snapshot`，否则送主程序只读视图。
- **IMU**：`route == "/imu"` 或诊断激活时随状态帧高频推送；否则每 0.5 秒推一次。由于 iOS 不发 `/imu`，IMU 页实际只以 0.5 秒节奏刷新。
- **调参**：约每秒一次，仅在 `route in ("/","/pad","/settings")` 时推送。
- **手柄 `pad`**：`pad_visible=true` 时 10 Hz，否则每 1 秒推一次；长列表字段（`skills/actions/combos/sounds`）未变化时可省略并带 `"lists_same": true`。iOS 不依赖这些列表做实时操作。
- **日志**：`log` 转发器独立于 `visible` 推送新日志。

### 3.4 命令发送与回执

客户端发往 Studio：

```json
{"t":"cmd","id":"ios-1-1760000000","name":"pad.op","args":{"op":"stand"}}
```

- `id` 由客户端生成并唯一；iOS 等待同 `id` 的 `result`，超时后按失败处理。
- 服务端 `result` 形状：

```json
{"t":"result","id":"ios-1-1760000000","ok":true,"reason":null,"data":{…}}
```

失败时通常 `ok:false` 且带 `reason`（少数端点用 `error`）。iOS 的 `CommandResult.message` 优先取 `reason`，其次 `error`。

- 命令在后台任务中执行（如扫描、连接、录制等），因此回执可能晚于客户端超时；超时只表示客户端不再等待，不会取消后端操作（卸力等安全性操作尤其如此）。
- 所有命令名必须在官方 `COMMANDS` 集合内：`relax`、`autonomous`、`servo.open`、`servo.close`、`servo.op`、`servo.ports`、`imu.op`、`calib.op`、`pad.op`、`onboard.op`、`battery.op`、`tune.op`、`net.op`、`check.op`。

**阻塞与互斥**（以后端当前状态为准，失败时回 `ok:false` + `reason`）：

- 软件更新安装中：仅允许 `relax`、`servo.ports` 与少量停止/归零类 `pad.op`（如 `stop`、`action_stop`、`walk_stop`、`motion stop/idle_stop/record_finish`、关闭音频开关），其余命令被拒并提示更新进行中。
- IMU 标定 / 类型切换会话未结束：拒绝 `autonomous`、`pad.op`、`tune.op`、`servo.open`、`servo.op`、`calib.op` 等（卸力仍可用）。
- 手柄映射进行中：拒绝 `autonomous`、`tune.op`、`servo.open`、`servo.op`、`calib.op`、`imu.op` 等，需先完成或取消映射并回中。

### 3.5 主要命令与参数

以下是 iOS 界面实际使用或文档中需要说明的命令。未列出的操作可通过对应原始 JSON 入口透传，后端字段以实际版本为准。

#### `relax`（急停 / 卸力）

```json
{"name":"relax","args":{}}
```

- 顶栏每个页面都有「卸力」按钮。返回 `ok` 表示后端接受/回读状态，具体语义由后端状态机决定（`estop` 字段给出 `confirmed` / `unconfirmed` 等）。
- 更新、标定阻塞期间仍可使用。

#### `autonomous`

```json
{"name":"autonomous","args":{"on":true}}
```

后端等价于转发 `pad.op {op:"autonomous", on}`。

#### `servo.open` / `servo.close` / `servo.op` / `servo.ports`

- 进入舵机页自动发送：

```json
{"name":"servo.open","args":{}}
```

若鸭子正在走 / 策略运行 / 站起中，后端会拒绝接管（避免关节冻在半步）；可带可选 `port`（台架模式串口）。

- 离开舵机页发送：

```json
{"name":"servo.close","args":{"if_idle":true}}
```

  `if_idle:true` 时，若仍有舵机保持使能、正在校准/运动、别处仍在舵机页或读不到扭矩，后端不交还主程序而是保留会话；`ok:true` 的 `reason` 会说明保留原因。不带参数则请求交还主程序。

- `servo.op` 常用 `op`（iOS 页面按钮）：

| op | 参数示例 | 说明 |
|---|---|---|
| `scan` | `{"op":"scan","ids":"20-24,30-34,10-14"}` | 扫描总线 |
| `goal` | `{"op":"goal","id":20,"pos":2048}` | 单颗目标位置 |
| `torque` | `{"op":"torque","on":1}` | 全部扭矩开 |
| `stop` | `{"op":"stop"}` | 停止运动 |
| `idle` | `{"op":"idle","on":true}` | 舵机页「灵动」开关 |
| `official` | `{"op":"official","key":"stand","seconds":1.5,"mode":"profile","acc":100}` | `key`: `zero/stand/sit/fold` |
| `poses` | `{"op":"poses"}` | 列出保存姿态（`data.poses`） |
| `save_pose` | `{"op":"save_pose","name":"…"}` | 保存当前姿态 |
| `go_pose` | `{"op":"go_pose","file":"…","seconds":1.5,"mode":"profile","acc":100}` | 调用姿态 |
| `delete_pose` | `{"op":"delete_pose","file":"…"}` | 删除姿态 |
| `find` | `{"op":"find"}` | 扫描 0–253 总线设备；`data.found` 每项含 `id/known/joint/kind`（`kind:"imu"` 表示 200 号 IMU 小板）及可选 `firmware/model`，`data.missing` 为标准 15 个位置里缺失的 ID。耗时较长，iOS 超时设 45 秒 |
| `set_id` | `{"op":"set_id","old":1,"new":20}` | 改舵机 ID（写 EEPROM）；0–253，200 号保留，目标 ID 已被占用（撞号）或卸力锁定时后端拒绝；成功后 `data:{ok,old,new}`。iOS 写完后自动重新 `find` |

其余高级操作（中位校准、方向、P/D、限力、寄存器等）通过原始 `servo.op` JSON 发送，后端以当前版本支持为准。`servo.ports` 返回串口列表/当前串口/模拟状态与舵机状态，iOS 未做独立 UI。

#### `pad.op`

iOS 发送的 `args` 均带 `op`（由 `client.padOp(op, extra)` 拼接）：

| op | 额外参数 | 说明 |
|---|---|---|
| `drive` | `{"open":true}` / `{"on":false}` | 进入手柄页初始化 / 离开停止驱动 |
| `sticks` | `{"mode":"drive"|"head","lx":0,"ly":0,"rx":0,"ry":0,"seq":N}` | 约 10 Hz 发虚拟摇杆与实体手柄叠加值；`x` 右为正、`y` 下为正，范围 -1..1；后端约 0.5 秒收不到帧会自动刹车 |
| `stand` / `sit` / `walk` / `stop` / `step` / `walk_stop` | `{}` | 基础站坐走停；`step` 走一小步，`walk_stop` 停下站好 |
| `skill` | `{"name":"roulade"}` 等 | 执行模型库/内置技能 |
| `sound` | `{"tag":"chirp"|"greet"}` | 叫声 |
| `autonomous` | `{"on":true}` | 自主开关 |

官方还支持 `op:"motion"`（动作录制/回放/灵动）、`action_stop`、`audio` 等；**本 iOS 版未实现对应 UI**。`pad.op stop` 在软件更新阻塞期间被允许，用于停止运动。

#### `onboard.op`

```json
{"name":"onboard.op","args":{"op":"done","step":"servo_zero","confirmed":false}}
{"name":"onboard.op","args":{"op":"skip","step":"imu","confirmed":true}}
{"name":"onboard.op","args":{"op":"undone","step":"…"}}
{"name":"onboard.op","args":{"op":"unskip","step":"…"}}
{"name":"onboard.op","args":{"op":"confirm_servo","confirmed":false}}
```

`op` 可为 `done / skip / undone / unskip / confirm_servo`。需要二次确认的步骤，未带 `confirmed:true` 后端会拒绝并返回原因；iOS 的 `DashboardView` 根据行内 `ask` 弹出确认。

#### `calib.op`

- 预览：`{"op":"preview"}` → `ok:true` + `data`（要写入内容与准备项等）。
- 提交写入：`{"op":"commit"}`。
  - 后端先推 `commit` 事件 `{"t":"commit","phase":"started","msg":"开始写进主程序：会重启主程序（约 20 秒），鸭子会先卸力"}`，并立即回 `result {ok:true, data:{started:true, readiness:…}}`（未准备好则 `ok:false` 且 `data.readiness` 给出原因）。
  - 后台继续推 `running`（可带 `detail`），最终推：

```json
{"t":"commit","phase":"done","ok":true,"reason":null,"detail":{}}
{"t":"commit","phase":"failed","ok":false,"reason":"…","detail":{}}
```

iOS 的 `StudioClient` 将 `commit` 事件保存到 `client.commitProgress` 并显示在标定页。

#### `imu.op`

iOS 界面发送：

```json
{"op":"hold"}
{"op":"verify","confirmed":true,"mount_wxyz":[w,x,y,z]}
{"op":"redo-start","confirmed":true}
{"op":"redo-cancel","confirmed":true}
{"op":"coarse-capture","phase":"stop|sit|…","…": "以后端要求为准"}
{"op":"profile-select","profile":"legacy"|"qinmo","confirmed":true}
```

官方完整 `imu.op` 还支持 `solve`、`import-mount` 等；iOS 的完整 `solve` 需要手动在原始 JSON 卡片中拼装 `samples` 与 `basis_mount_wxyz` 等字段（部分实现）。建议操作前先扶稳鸭子并停止策略，按页面提示执行。

#### `tune.op`

```json
{"op":"body"}
{"op":"save_body","body":{"total_g":…,"trunk_g":…,"head_g":…,"leg_left_g":…,"leg_right_g":…,"foot":"…","note":"…"}}
```

- `save_body` 只保存到 Studio，供 `/api/profile` 导出，不修改鸭子配置。
- 其余调参修改操作在后端当前版本被拒绝（`cap.can_edit=false`，只读）。

#### `check.op`（走路体检）

iOS 发送的操作：

| op | 参数 | 说明 |
|---|---|---|
| `view` / `status` | `{}` | 读取体检视图与当前状态 |
| `start` | `{"action":"…"}` | 开始一段体检录制 |
| `stop` | `{"discard":false|true}` | 结束并保存或丢弃 |
| `get` | `{"id":"记录ID"}` | 读取报告 |
| `drive_start` / `drive_hb` / `drive_stop` | `drive_start` 带 `action/pct/seconds` 等 | 固定指令走、心跳与停止 |
| `edit` | `{"id":"…","note":"…", …}` | 编辑备注/落点 |
| `export` | `{"id":"…"}` | 导出（iOS 在页内显示 JSON 并复制） |
| `delete` | `{"id":"…"}` | 删除记录 |

#### `battery.op`

```json
{"op":"get"}
{"op":"set","values":{"preset":"2s_liion"|"bench","warn_pct":30,"red_pct":15,"load_floor_v":6.9,"cal_offset_v":0.0}}
{"op":"calibrate","measured_v":7.62}
```

- `get` 返回 `data.settings/defaults/ranges/presets` 等，iOS 据此校验表单。
- `calibrate` 返回 `{ok?, offset, confirm, reason, servo_v}` 等；当用户确认后将 `offset` 通过 `set {values:{cal_offset_v}}` 应用。

#### `net.op`

```json
{"op":"scan"}
{"op":"connect","ssid":"…","psk":"…"}
{"op":"forget","ssid":"…"}
{"op":"hotspot-up"}
{"op":"hotspot-down","ssid":"可选"}
```

- `connect` 先回执“开始切换”，实际切换在后台进行；切换会导致当前 WebSocket 断开。
- 网络切换后 iOS 不会自动探测新地址，需要用户重新连接并修改服务器地址。

#### `servo.ports`

官方命令，返回串口列表、当前串口与模拟状态（`data:{ports, port, sim, state}`）；iOS 当前没有独立界面，但列在协议中供参考。

---

## 4. 原始字节上传汇总

以下两个端点**不是 multipart/form-data**，请求体即文件字节；iOS 通过 `client.upload` 发送，并附带 `Origin`、`X-CSRF`：

| 端点 | 查询参数 | 大小上限 | iOS 入口 |
|---|---|---|---|
| `POST /api/models/import` | `filename`（必填）、`name`、`kind=action` 可选 | 64 MiB | 模型库 → 导入 |
| `POST /api/updates/upload` | 无 | 160 MiB | 软件更新 → 离线更新包（仅 `.tar`） |

---

## 5. 官方存在但本 iOS 版未实现 / 未使用的协议

| 路径 / 能力 | 说明 |
|---|---|
| `WebSocket /media-ws` | 官方转发到本机 `mediad` 信令端口的 WebRTC 视频信令代理；iOS 未连接，因此没有摄像头实时画面。 |
| `GET /m` → `307 /m.html`、`/api/asr` | 手机离线说话页面与板载 ASR；iOS 未实现。 |
| `GET /ca.crt` | 本地自签 HTTPS 的 CA 下载；iOS 未内置安装引导。 |
| `POST /api/ai` 的 `tts_get / tts_save / tts_test / tts_preview / tts_stop` | 官方 TTS 设置、试听与停止；iOS 未接入。 |
| AI 摄像头画面与动作工具 | 官方 `chat` 可带摄像头/工具配置；iOS 固定 `allow_camera:false`，不渲染 `camera_image`，不提供工具开关。 |
| `pad.op op:"motion"` 等 | 官方网页动作录制、回放、暂停、改名、删除与灵动；iOS 未接入。 |
| 官方 13 种情绪（`robot.do <名字>`） | iOS 未提供列表与入口。 |
| `/ws` 心跳中的 `/imu` 路由 | 官方网页可在 IMU 页发 `route:"/imu"` 获得高频推送；iOS 无此路由，仅保留 0.5 秒周期快照与原始 `imu.op`。 |

---

## 6. 联调与安全提示

- 所有会驱动机器人的命令（`relax` 除外）都应先在真实硬件上确认姿态、空间与供电；测试时先从只读页和「卸力」按钮开始。
- 软件更新、恢复备份、写进主程序、关机等操作会重启服务或主程序；期间请扶稳鸭子，不要断电。
- 网页登录密码是官方 `/api/ai`（含 TTS）与 SSH 的「打开密码登录 / 登记公钥」等操作的后端前置条件；麦克风、语音蓝牙与部分更新能力的具体要求以后端版本和 root 小助手为准。网页登录密码与 SSH 系统密码（`radxa`）互相独立。
- 诊断包、档案和备份可能包含网络、配置与 API Key；分享前请确认对象可信。
- 本工程尚未与真实鸭子联调；以上协议细节来自官方源码与文档对照，真实字段/行为以鸭子上的后端版本为准。
