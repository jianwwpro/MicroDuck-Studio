# App Store 上架与审核指南（MicroDuck Studio）

本文基于当前代码扫描结果，说明提交 App Store 前需要准备什么，以及“审核员没有机器鸭、无法连接 App”的解决方式。**本文不是法律意见**，正式提交前请以 Apple 最新审核指南、App Store Connect 要求及适用法律为准。

---

## 1. 审核员无法连接硬件：已内置「演示模式」

本 App 的核心功能依赖一台局域网里的 Microduck 机器鸭（官方 Studio 后端）。审核员没有硬件时，原本会停在「连接 Studio」页，属于 **Guideline 2.1 – App Completeness** 的高风险场景。

代码已加入本地演示模式：

- **入口**：启动后连接页顶部卡片「没有连接真实鸭子？」→ **进入演示模式（无需硬件）**。
- **数据来源**：全部来自 `Core/DemoData.swift` 的内置样例，不访问网络、不连接真实机器人、不请求云端 AI。
- **界面标识**：主界面顶部始终显示橙色横幅「演示模式 · 内置样例数据，不会连接或控制真实机器人」，右侧有「退出演示」按钮；退出后回到连接页。
- **可体验内容**：
  - 总览：官方 3D CAD 鸭子（可旋转/缩放/回正）、状态仪表、站起/坐下/停止/自主（3D 姿态随操作变化）、卸力；
  - 手柄：虚拟双摇杆、站起/坐下/开始走/停止/动作快捷按钮；
  - 舵机：15 颗舵机样例、目标位滑杆、官方姿势、姿态保存、**新舵机编号**（找舵机、选择目标、写 ID 流程）；
  - 动作 / 模型库 / 玩法 / 手柄按键 / 传感器 / 配网 / 软件更新 / SSH / 电池 / 日志诊断 / 调参 / IMU / 走路体检 / 标定写入等页面都有样例数据或明确提示；
  - **演示模式不包含 AI 与语音功能**：「更多」中不显示「AI 与语音」入口，`/api/ai` 在演示模式返回不可用；真实设备模式下 AI 仍是可选的、需要用户自备 API Key 的功能；
  - 涉及真实写入、重启、更新、SSH 等操作在演示模式中只返回「演示模式…」提示，不会真的执行。
- **3D 模型**：随 App 打包官方 `model/model.json` + `meshes.bin`，不依赖网络；即使离线也能显示。

### 建议的 App Review 说明（可直接粘贴到 App Review Information）

中文：

```text
本 App 是 Microduck 机器鸭的工具类客户端，正常使用需要连接用户局域网中的机器鸭（默认 http://10.42.0.1:8000）。

审核员没有硬件时，请按以下步骤查看完整界面：
1. 启动 App，在连接页点击“进入演示模式（无需硬件）”。
2. App 将使用内置演示数据进入主界面；顶部橙色横幅会一直标明“演示模式 · 内置样例数据，不会连接或控制真实机器人”。
3. 可浏览总览（含 3D 模型）、手柄、舵机、动作及“更多”中的全部功能页面；演示模式不会访问网络或控制真实设备。
4. 点击顶部“退出演示”可回到连接页。

真实设备连接方式（仅作说明，审核无需操作）：
- 手机与机器鸭连接同一 Wi-Fi，或在连接页扫描局域网/手动输入机器鸭地址（如 http://192.168.1.x:8000）。
- 使用用户在机器鸭本机设置的网页登录密码登录（无密码的鸭子会直接进入）；App 不创建开发者账号。
- 演示模式不包含 AI 与语音功能（「更多」中不显示该入口）。真实设备模式下的 AI 文字试聊是可选功能：用户需先设置网页密码，并在自己的机器鸭上填写自己的第三方 AI API Key；默认不连接任何云端服务。

App 不含广告、分析 SDK 或跨 App 跟踪；未实现摄像头实时视频。
```

English:

```text
MicroDuck Studio is a utility client for the Microduck robot. Normal use requires a Microduck robot on the user's local network (default: http://10.42.0.1:8000).

For reviewers without hardware, a built-in Demo Mode is available:
1. Launch the app and tap "Enter Demo Mode" on the connection screen.
2. The app opens the full interface with local sample data. An orange banner at the top always states that Demo Mode uses built-in sample data and will not connect to or control a real robot.
3. Browse Dashboard (with the 3D CAD model), Gamepad, Servos, Actions, and all pages under "More". No network requests are made and no real device is controlled in Demo Mode.
4. Tap "Exit Demo" in the top banner to return to the connection screen.

Demo Mode does not include AI or voice features (the "AI & Voice" entry is hidden in "More"). For reference only (not required for review): on a real device, connect the iPhone to the same Wi-Fi as the duck, enter the robot's Studio address (or scan LAN), and sign in with the web password configured on that robot. The app does not create developer accounts. Optional AI chat in real-device mode requires a user-supplied third-party API key configured on the robot; no AI cloud service is enabled by default.

The app contains no ads, analytics SDK, or cross-app tracking. Live camera video is not implemented.
```

> 如果审核员仍然要求更多证明，可额外录制一段不露敏感信息的演示视频（展示演示模式 + 真实设备连接流程），在 App Review Information 中附上可访问的视频链接。不要提供虚假的演示账号或远程真实机器人控制权限。

---

## 2. 代码扫描发现并已修复的上架项

| 项目 | 之前的问题 | 当前处理 |
|---|---|---|
| App 图标 | `Assets.xcassets` 缺失，`ASSETCATALOG_COMPILER_APPICON_NAME` 为空，无法通过上架校验 | 新增 `Assets.xcassets/AppIcon.appiconset`（1024×1024、无透明通道，基于随包官方 CAD 模型的正面渲染图 + 蓝图网格背景），`project.yml` 设置 `AppIcon`；已确认产物含 `Assets.car` 与 `AppIcon60x60@2x.png` |
| 3D 模型资源 | `project.yml` 的 `resources:` 未被 XcodeGen 采用，`model.json`/`meshes.bin` 未进 bundle | 改为 `sources` + `buildPhase: resources`；已确认产物包含模型；并支持从 Studio 同步模型 |
| 审核员无法进入 | 无硬件只能停在连接页 | 新增登录页「进入演示模式」+ 全局演示横幅；`DemoData.swift` 提供本地样例与模拟命令 |
| ATS 过宽 | `NSAllowsArbitraryLoads = true` 可能被审核问询 | 改为仅 `NSAllowsLocalNetworking = true`，覆盖局域网 IP / `.local` / 非限定主机名的 HTTP；不再全局关闭 ATS |
| 隐私清单 | 无 `PrivacyInfo.xcprivacy`（使用 `UserDefaults` 需要声明理由） | 新增 `PrivacyInfo.xcprivacy`：不跟踪、无第三方 SDK、`NSPrivacyAccessedAPICategoryUserDefaults` 理由 `CA92.1`；已复制进 bundle |
| 加密出口合规 | 未声明 | Info.plist 增加 `ITSAppUsesNonExemptEncryption = false`（仅使用系统标准 HTTPS/TLS，无自研加密；若以后加入自定义加密需重新评估） |
| 本地网络权限 | 已有 `NSLocalNetworkUsageDescription` | 保留；局域网扫描只在用户主动点击时发送只读 `/healthz` |
| App 分发/签名 | 缺少 Team 保存，重新生成工程丢失签名 Team | `project.yml` 固定 `DEVELOPMENT_TEAM: 238E8D8857`（可按实际团队修改） |

---

## 3. 仍需你在 App Store Connect / 代码库外完成的事项

这些无法只靠改代码完成：

1. **隐私政策 URL（必需）**、**用户协议 URL** 与 **技术支持 URL（必需）**
   - 已通过 `gh share` 发布到 GitHub Pages：
     - 隐私政策：https://jianwwpro.github.io/share/s/microduck-studio-privacy/
     - 用户协议：https://jianwwpro.github.io/share/s/microduck-studio-terms/
   - 本地源文件：`legal/PRIVACY_POLICY.md`、`legal/TERMS_OF_SERVICE.md`（修改后需重新发布更新）。
   - 技术支持 URL 可使用 `https://github.com/jianwwpro` 或另行托管支持页面；正式提交前确认运营者名称和联系邮箱是否与实际 App Store 主体一致。
2. **App Store Connect 的 App 隐私（Nutrition Label）**
   - 本 App 自身没有开发者服务器、广告、分析 SDK 或跟踪；服务器地址与本地模型缓存只保存在设备本地。
   - 但用户可配置自己的第三方 AI 服务：聊天内容与 API Key 由用户填写的服务商处理。**需要在隐私政策中明确披露第三方处理，并按 App Store Connect 问卷如实回答**（如“用户内容/其他数据”是否与第三方共享）。如不确定，建议选“数据收集：否（开发者不收集）”，同时在隐私政策中说明可选第三方 AI 服务；最终以 Apple 审核沟通为准。
3. **App 审核信息**
   - 联系人姓名、电话、邮箱；
   - 演示说明见第 1 节；
   - 若后台或网络需要说明，写清默认 `10.42.0.1:8000` 为局域网设备地址，非开发者服务器；
   - 备注：本 App 不创建账号；登录凭据是用户自己机器鸭上的本地网页密码。
4. **截图与元数据**
   - 使用演示模式截图，不要用伪造的假数据冒充真实设备；可以标注“演示模式”或使用真实设备截图；
   - App 名称、副标题、关键词不要声称“自动控制/无需配置”等超出实际能力的描述；不要使用 Apple 商标；
   - 年龄分级问卷按实际功能填写（含 AI 聊天可能产生不可控内容，建议保守选择；若上架中国大陆区，还需注意生成式 AI 合规声明）。
5. **中国大陆区上架（如适用）**
   - 中国区 App Store 需提供 **APP 备案号**（ICP 备案号末尾带字母，不是普通网站备案号）；不打算上架大陆可在「价格与销售范围」取消中国大陆。
   - 若在大陆区提供 AI 聊天，Apple 还要求在合规信息中声明 AI 功能并提供大模型/算法备案或第三方授权材料。
   - 详见团队此前关于 App 备案的讨论；工信部规则与 Apple 要求以提交时最新版本为准。

---

## 4. 审核风险点与建议处理

### 4.1 Guideline 2.1 App Completeness（已重点处理）

- 已通过演示模式解决无硬件审核问题；
- 演示模式功能必须保持可用，发布前自测每个页面都能打开，不出现红色崩溃或明显空白；
- 不要把演示模式隐藏起来；审核说明里明确给出入口路径，避免审核员以为 App 无法使用。

### 4.2 AI 对话（可选第三方服务）风险

当前实现：

- AI 功能默认不是开箱即用的：需要设置网页密码，并且用户在机器鸭上配置自己的第三方 API Key；
- 开发者不提供 AI 代理服务器，也不内置 API Key；
- 文本回复由第三方模型生成，App 固定 `allow_camera:false`，不显示 AI 摄像头图像，也不执行 AI 动作工具。
- **演示模式已隐藏整个「AI 与语音」入口**，`/api/ai` 在演示模式返回「演示模式不包含 AI 功能」，因此无硬件审核员不会接触到 AI 页面；但真实设备连接后仍可用可选 AI 功能，App 二进制和元数据仍应按实际包含 AI 功能如实披露。

审核风险：

- **Guideline 1.2 / 用户生成内容**：如果审核认为 AI 聊天属于用户生成内容服务，可能要求内容过滤、举报、屏蔽机制与年龄分级；当前代码没有举报/屏蔽 UI。
- 若审核被追问，建议：
  1. 在「AI 与语音」页面增加更醒目的“第三方生成内容可能不准确/不适当，请勿输入隐私信息”提示（目前已有部分说明，可在提交前加强）；
  2. 在 App Review Notes 强调“AI 功能仅为可选的自带 Key 客户端，不提供公开社区或开发者运营内容服务”，并在年龄分级中如实填写；
  3. 若首版审核受阻，可暂时通过功能开关在首版隐藏 AI 面板（保留后续版本），先通过核心工具类审核。代码层面加一个远程/本地开关即可做到。

### 4.3 局域网扫描与本地网络权限

- 扫描仅在用户点「扫描当前局域网」后发起，只探测当前 `/24` 的 8000 端口 `GET /healthz`，不登录、不写入、不上传数据。
- 隐私政策与审核备注需说明：这是为了发现同一 Wi-Fi 下的机器鸭，而不是扫描用户网络内容或做广告追踪。
- `NSLocalNetworkUsageDescription` 已说明用途。

### 4.4 SSH / 软件更新 / 固件更新 / 备份恢复 / 关机

这些是高风险系统操作，但均：

- 需要先连接用户自己的机器鸭、登录其网页密码；
- 有二次确认与安全提示；
- 演示模式中不会真正执行，只回演示提示。

审核备注里可简要说明：这些是用户自有硬件的维护功能，App 不提供远程服务器、不托管固件包，软件更新由用户自己的机器鸭执行。

### 4.5 登录与账号

- App 没有开发者账号体系，也没有注册/登录开发者服务器的流程；连接页的“密码”是用户自己机器鸭上的本地网页密码。
- 因此不需要实现 Apple 5.1.1(v) 的“App 内删除账号”功能；但如果未来增加云端账号，必须补上账号删除入口。

### 4.6 知识产权与许可

- 3D 模型的 Apache-2.0 声明在 `MicroDuckStudio/Resources/MODEL_NOTICE.md`，已随 bundle 打包；如需在 App 内展示开源许可，可在设置/关于页增加“开源许可”链接（当前“这台鸭子”卡片有说明但未提供完整许可文本页）。
- 确认 App 名称、图标、截图不侵犯 Pollen Robotics / Microduck 官方商标或第三方素材；图标由随包官方 CAD 模型（Apache-2.0）正面渲染生成并叠加自绘背景，`MODEL_NOTICE.md` 已随包保留。
- 不要打包来源不明的模型、音频、图片。

### 4.7 其他技术检查

- **无广告 / 无统计 SDK / 无 ATT 弹窗**：当前代码没有第三方 SDK，不需要 `NSUserTrackingUsageDescription`。
- **ATS**：已缩小为仅局域网；如用户必须使用公网自签 HTTPS 域名，需要在 App 内引导安装/信任 CA；当前未实现 CA 安装引导，文档已标注。
- **相机/麦克风**：App 不采集手机摄像头或麦克风，不会请求相机/麦克风权限；AI 语音/麦克风自测是让机器鸭录音，不是 iPhone 麦克风。
- **后台能力**：无后台定位/音频/蓝牙扫描；`GamepadManager` 只监听系统连接的手柄。
- **崩溃与性能**：3D 模型法线生成在后台线程，模型解码后共享几何体；提交前在最低支持机型上验证启动速度和演示模式切换。
- **TestFlight**：先用内部 TestFlight 测试演示模式全页面、无网络环境、飞行模式；确认无崩溃、无“请先连接”死路。

---

## 5. 隐私政策（已发布）

已发布到 GitHub Pages： https://jianwwpro.github.io/share/s/microduck-studio-privacy/

用户协议： https://jianwwpro.github.io/share/s/microduck-studio-terms/

本地源文件：`legal/PRIVACY_POLICY.md`、`legal/TERMS_OF_SERVICE.md`。以下保留草稿内容供对照；如修改运营主体或联系邮箱，请同步更新本地文件并重新发布。

```markdown
# MicroDuck Studio 隐私政策

生效日期：[YYYY-MM-DD]

MicroDuck Studio（以下简称“本 App”）是由 [开发者/主体名称] 提供的 Microduck 机器鸭局域网工具客户端。我们重视你的隐私。本政策说明本 App 如何处理信息。

## 1. 我们不收集的信息
本 App 不提供开发者运营的云端账号或后端服务，不包含广告、分析 SDK 或跨 App 跟踪技术。我们不会收集、出售或共享你的个人身份信息、位置、通讯录、照片或设备标识符用于追踪。

## 2. 本 App 在本地保存的信息
- 你填写的 Studio 服务器地址（例如 http://192.168.1.132:8000）保存在设备本地，用于下次连接；
- 你从 Studio 同步的 3D 模型缓存保存在设备本地的 Application Support 目录；
- AI 对话内容仅保存在内存中用于当前会话显示，不持久化保存；
- 网页登录密码和 AI API Key 仅在你主动输入时发送给你自己的机器鸭或你选择的第三方服务，本 App 不将其上传给开发者，也不在本地持久化保存密码；
- 导出的诊断包、日志或备份文件只有你在系统分享面板主动分享时才会离开本 App。

## 3. 本地网络访问
本 App 需要访问本地网络（Wi-Fi），用于：
- 连接你局域网中的 Microduck 机器鸭的 Studio 服务（默认端口 8000）；
- 在你主动点击“扫描局域网”时，检测同一局域网内 8000 端口上响应的 Studio 服务。
扫描只发送只读的健康检查请求，不读取或上传你的其他网络数据。

## 4. 可选第三方服务
如果你选择在机器鸭上配置第三方 AI 服务（如豆包/OpenAI 兼容接口）并主动使用 AI 文字试聊，你的输入内容与 API Key 将由该第三方服务商按其隐私政策处理。该功能默认不启用，且由你自行选择服务商并承担相应费用与风险。我们不会接收或存储这些请求内容。

## 5. 权限
本地网络权限用于发现和连接你的机器鸭。本 App 不请求相机、麦克风、定位、通讯录或照片权限。

## 6. 数据安全与共享
本 App 不向开发者服务器传输数据。请注意，局域网通信与你的机器鸭配置由你自行管理；请妥善保管机器鸭的网页密码、API Key 及导出的诊断/备份文件。

## 7. 儿童隐私
本 App 并非专门面向儿童设计。请勿让儿童在无成人监护下操作真实机器鸭。

## 8. 政策更新与联系方式
如本政策更新，我们会在本页面发布新版本。如有问题，请联系：[你的联系邮箱]。
```

---

## 6. 提交前核对清单

- [ ] 在 `project.yml` 中确认 `DEVELOPMENT_TEAM` 与 Bundle ID（默认 `com.microduck.studio`）；如与他人团队冲突需修改 Bundle ID。
- [ ] 已重新运行 `xcodegen generate` 并用 Xcode 真机/模拟器编译通过。
- [ ] App Icon 无透明通道、1024×1024；启动图正常。
- [ ] 隐私政策 URL（https://jianwwpro.github.io/share/s/microduck-studio-privacy/ ）、用户协议 URL（https://jianwwpro.github.io/share/s/microduck-studio-terms/ ）和技术支持 URL 可公开访问（GitHub Pages 发布后可能需要约 1 分钟生效）。
- [ ] App Store Connect 隐私问卷与隐私政策一致。
- [ ] App Review Information 填写演示模式入口和中英文说明。
- [ ] 在飞行模式下完整走一遍演示模式：所有 Tab 与常见页面能打开；退出演示回到连接页；无崩溃。
- [ ] 真实设备验证：局域网扫描、连接/登录、3D 模型、舵机页进入/离开、急停等（审核不要求，但发布前应做）。
- [ ] App 截图、名称、描述准确，不使用误导性“全自动”“无需配置硬件”等表述。
- [ ] 中国大陆区：如上架需 APP 备案号；如含 AI 功能需完成 AI 合规声明/材料；不打算上架则取消勾选中国大陆。
- [ ] 年龄分级问卷按 AI 聊天/真实机器人控制等实际功能填写。
- [ ] 出口合规 `ITSAppUsesNonExemptEncryption=false` 与实际情况一致（没有自研加密算法）。
