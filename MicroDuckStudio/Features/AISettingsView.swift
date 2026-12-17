import SwiftUI

/// 「AI 与语音」页：AI 连接管理 + 文字试聊（/api/ai）、麦克风输入源与自测（/api/microphone、/api/microphone-test）、
/// 语音蓝牙管理（/api/voice-bluetooth、/api/voice-components）。
/// 说明：官方 TTS 语音回复的完整设置（音色 / 试听 / 模型工具开关）以及 AI 摄像头取帧在本 iOS 版本中为 partial / 未实现；
/// 本页保留 AI 文字试聊、连接管理（不含画面）以及语音输入源与蓝牙管理。
struct AISettingsView: View {
    @EnvironmentObject var client: StudioClient

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !client.hasPassword {
                    Banner(kind: .warn, text: L("请先在「服务器与安全」设置网页登录密码"))
                } else {
                    AIChatPanel()
                }
                MicrophonePanel()
                VoiceBluetoothPanel()
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
    }
}

// MARK: - AI 连接与文字试聊

private struct ChatLine: Identifiable {
    let id = UUID()
    let role: String
    var content: String
    var cameraImage: String?
}

private struct AIChatPanel: View {
    @EnvironmentObject var client: StudioClient
    @State private var ai: [String: JSONValue]?
    @State private var loading = false
    @State private var loadError: String?
    @State private var passwordRequired = false
    @State private var busyKey: String?
    @State private var message: String?
    @State private var messageOK = true
    @State private var selectedID = ""
    @State private var name = ""
    @State private var provider = "doubao_ark"
    @State private var baseURL = "https://ark.cn-beijing.volces.com/api/v3"
    @State private var model = ""
    @State private var authMode = "bearer"
    @State private var apiKey = ""
    @State private var clearKey = false
    @State private var chatInput = ""
    @State private var history: [ChatLine] = []
    @State private var chatError: String?
    @State private var testResult: String?

    private let arkURL = "https://ark.cn-beijing.volces.com/api/v3"

    private var connections: [[String: JSONValue]] {
        ai?.list("connections").compactMap(\.objectValue) ?? []
    }
    private var currentID: String? { ai?.text("current_id") }
    private var saved: [String: JSONValue]? {
        guard !selectedID.isEmpty else { return nil }
        return connections.first(where: { $0.text("id") == selectedID })
    }
    private var dirty: Bool {
        if selectedID.isEmpty {
            return !name.isEmpty || !model.isEmpty || !apiKey.isEmpty || !baseURL.isEmpty || clearKey
        }
        guard let s = saved else { return false }
        return name != (s.text("name") ?? "")
            || provider != (s.text("provider") ?? "doubao_ark")
            || baseURL != (s.text("base_url") ?? "")
            || model != (s.text("model") ?? "")
            || authMode != (s.text("auth_mode") ?? "bearer")
            || !apiKey.isEmpty || clearKey
    }
    private var ready: Bool {
        !passwordRequired && saved?.flag("ready") == true && !dirty && busyKey == nil && !loading
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            connectionCard
            formCard
            chatCard
        }
        .task { await loadAI() }
    }

    // MARK: 连接列表

    private var connectionCard: some View {
        StudioCard(L("AI 连接"), systemImage: "brain.head.profile", trailing: AnyView(
            Button { Task { await loadAI() } } label: { Image(systemName: "arrow.clockwise") }
                .disabled(loading)
        )) {
            if loading && ai == nil { CenteredProgress(text: L("正在读取 AI 设置…")) }
            if passwordRequired {
                InlineMessage(text: loadError ?? L("请先设置网页密码再使用 AI 连接"))
            } else if let loadError {
                InlineMessage(text: loadError)
            }
            if let message { Banner(kind: messageOK ? .ok : .error, text: message) }
            if let ai {
                InfoRow(label: L("语音默认模型"), value: currentName ?? L("未选择"), systemImage: "star")
                InfoRow(label: L("已保存连接"), value: "\(connections.count) / 10", systemImage: "list.bullet")
                if currentName != nil {
                    InfoRow(label: L("当前默认 id"), value: currentID ?? "—", systemImage: "number", monospaced: true)
                }
                Divider()
                ForEach(Array(connections.enumerated()), id: \.offset) { _, conn in
                    let id = conn.text("id") ?? ""
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(conn.text("name") ?? L("未命名草稿")).font(.subheadline.weight(.medium))
                            Text("\(providerLabel(conn.text("provider"))) · \(conn.text("model") ?? "—")")
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                            Text(L("id：%@ · 修订 %@", String(describing: id), String(describing: conn.int("revision").map(String.init) ?? "—")))
                                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if id == currentID { Pill(text: L("当前"), color: .green) }
                        if conn.flag("ready") { Pill(text: L("可测试"), color: .blue) } else { Pill(text: L("草稿"), color: .orange) }
                        Button(selectedID == id ? L("编辑中") : L("编辑")) {
                            choose(id)
                        }
                        .buttonStyle(SoftActionButtonStyle(tint: .blue))
                        .disabled(busyKey != nil)
                    }
                    Divider()
                }
                HStack(spacing: 8) {
                    ActionButton(title: L("新建连接"), systemImage: "plus.circle.fill", tint: .blue,
                                 disabled: busyKey != nil || connections.count >= 10) {
                        choose("")
                    }
                    ActionButton(title: L("刷新"), systemImage: "arrow.clockwise", tint: .teal, busy: loading, disabled: loading) {
                        Task { await loadAI() }
                    }
                }
                if let extra = ai["key_configured"]?.boolValue {
                    Text(L("Key 配置状态：%@", String(describing: extra ? L("已配置") : L("未配置")))).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var currentName: String? {
        guard let cid = currentID else { return nil }
        return connections.first(where: { $0.text("id") == cid })?.text("name")
    }

    // MARK: 连接表单

    private var formCard: some View {
        StudioCard(selectedID.isEmpty ? L("新建 AI 连接") : L("编辑连接"), systemImage: "slider.horizontal.3") {
            if passwordRequired {
                Text(L("设置网页密码后刷新本页即可配置。")).font(.caption).foregroundStyle(.secondary)
            } else {
                LabeledTextField(label: L("连接名称"), text: $name, placeholder: L("例如：豆包文字模型"))
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("提供商")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Picker(L("提供商"), selection: $provider) {
                        Text(L("豆包·方舟文字模型")).tag("doubao_ark")
                        Text(L("其他 OpenAI 兼容接口")).tag("openai_compatible")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: provider) { _, newValue in
                        baseURL = newValue == "doubao_ark" ? arkURL : ""
                        apiKey = ""
                        clearKey = false
                        clearConversation()
                    }
                }
                LabeledTextField(label: "Base URL", text: $baseURL, placeholder: L("https://服务地址/v1"))
                LabeledTextField(label: "Model ID", text: $model, placeholder: L("控制台提供的模型 ID 或接入点 ID"))
                LabeledTextField(label: "API Key", text: $apiKey, placeholder: saved?.flag("key_configured") == true ? L("已保存；留空保持同提供商与地址的 Key") : L("尚未配置，可先保存草稿"), secure: true)
                Toggle(L("清除已保存的 API Key"), isOn: $clearKey)
                    .font(.caption)
                    .onChange(of: clearKey) { _, _ in clearConversation() }
                Toggle(L("无需 API Key（仅本地服务）"), isOn: Binding(
                    get: { authMode == "none" },
                    set: { authMode = $0 ? "none" : "bearer" }
                ))
                .font(.caption)
                if let missing = missingFields, !missing.isEmpty {
                    Text(L("待补齐：%@。草稿可以保存，补齐并保存后才能测试与试聊。", String(describing: missing.joined(separator: "、"))))
                        .font(.caption).foregroundStyle(.orange)
                } else if dirty {
                    Text(L("有未保存的修改，请先保存。")).font(.caption).foregroundStyle(.orange)
                }
                if let testResult {
                    Banner(kind: .ok, text: L("测试成功"), detail: testResult)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ActionButton(title: L("保存连接"), systemImage: "square.and.arrow.down.fill", tint: .blue, prominent: true,
                                 busy: busyKey == "save", disabled: busyKey != nil || !dirty || (saved == nil && connections.count >= 10)) {
                        Task { await saveConnection() }
                    }
                    ActionButton(title: L("设为语音默认模型"), systemImage: "star.fill", tint: .orange,
                                 busy: busyKey == "select", disabled: busyKey != nil || saved == nil || currentID == selectedID) {
                        Task { await selectDefault() }
                    }
                    ActionButton(title: L("测试连接"), systemImage: "waveform.badge.magnifyingglass", tint: .green,
                                 busy: busyKey == "test", disabled: !ready) {
                        Task { await testConnection() }
                    }
                    ActionButton(title: L("删除连接"), systemImage: "trash.fill", tint: .red,
                                 busy: busyKey == "delete", disabled: busyKey != nil || saved == nil) {
                        Task { await deleteConnection() }
                    }
                }
            }
        }
    }

    private var missingFields: [String]? {
        guard !passwordRequired else { return nil }
        var out: [String] = []
        if name.trimmingCharacters(in: .whitespaces).isEmpty { out.append(L("连接名称")) }
        if baseURL.trimmingCharacters(in: .whitespaces).isEmpty { out.append("Base URL") }
        if model.trimmingCharacters(in: .whitespaces).isEmpty { out.append("Model ID") }
        let kept = saved?.flag("key_configured") == true
            && saved?.text("provider") == provider
            && saved?.text("base_url") == baseURL
            && !clearKey
        if authMode == "bearer" && apiKey.trimmingCharacters(in: .whitespaces).isEmpty && !kept {
            out.append("API Key")
        }
        return out
    }

    // MARK: 试聊

    private var chatCard: some View {
        StudioCard(L("文字试聊"), systemImage: "bubble.left.and.bubble.right.fill") {
            if passwordRequired || ai == nil {
                Text(L("请先配置并测试 AI 连接")).foregroundStyle(.secondary)
            } else {
                if let chatError { InlineMessage(text: chatError) }
                if history.isEmpty {
                    Text(L("暂无对话")).foregroundStyle(.secondary).padding(.vertical, 6)
                } else {
                    ForEach(history) { line in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(line.role == "user" ? L("你") : L("模型"))
                                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            Text(line.content)
                                .font(.footnote)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(9)
                                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
                TextEditor(text: $chatInput)
                    .font(.footnote)
                    .frame(minHeight: 72)
                    .padding(6)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .autocorrectionDisabled()
                    .disabled(busyKey != nil)
                    .onChange(of: chatInput) { _, newValue in
                        if newValue.count > 2000 { chatInput = String(newValue.prefix(2000)) }
                    }
                HStack(spacing: 8) {
                    ActionButton(title: L("发送"), systemImage: "paperplane.fill", tint: .blue, prominent: true,
                                 busy: busyKey == "chat", disabled: !ready || chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                        Task { await sendChat() }
                    }
                    ActionButton(title: L("清空对话"), systemImage: "xmark.bin", tint: .secondary,
                                 disabled: busyKey != nil || (history.isEmpty && chatInput.isEmpty)) {
                        chatInput = ""
                        clearConversation()
                    }
                }
                if !ready {
                    Text(chatBlockReason).font(.caption2).foregroundStyle(.orange)
                }
                RawJSONDisclosure(title: L("AI 设置原始快照（/api/ai）"), value: ai.map { .object($0) })
            }
        }
    }

    private var chatBlockReason: String {
        if loading { return L("正在读取 AI 设置…") }
        if selectedID.isEmpty { return L("请先选择一个已保存的连接。") }
        if dirty { return L("表单有未保存的修改，保存后才能测试与试聊。") }
        if saved?.flag("ready") != true { return L("当前连接尚未补齐并保存，或后端未标记 ready。") }
        return L("等待当前操作完成…")
    }

    // MARK: - 操作

    private func loadAI() async {
        guard !loading else { return }
        loading = true
        loadError = nil
        let resp = await client.get("/api/ai", timeout: 12)
        loading = false
        if resp.ok {
            var obj = resp.json.objectValue ?? [:]
            obj.removeValue(forKey: "ok")
            passwordRequired = false
            ai = obj
            let keep = selectedID
            if keep.isEmpty {
                if let cid = obj.text("current_id"), !cid.isEmpty {
                    choose(cid)
                } else {
                    fillForm(nil)
                }
            } else if let c = connections.first(where: { $0.text("id") == keep }) {
                fillForm(c)
            } else {
                choose("")
            }
        } else {
            let msg = resp.error ?? L("读不到 AI 设置")
            loadError = msg
            if resp.json["code"]?.stringValue == "password_required" || resp.status == 403 {
                passwordRequired = true
            }
        }
    }

    private func choose(_ id: String) {
        selectedID = id
        if id.isEmpty {
            fillForm(nil)
        } else if let c = connections.first(where: { $0.text("id") == id }) {
            fillForm(c)
        }
        clearConversation()
    }

    private func fillForm(_ item: [String: JSONValue]?) {
        name = item?.text("name") ?? ""
        provider = item?.text("provider") ?? "doubao_ark"
        baseURL = item?.text("base_url") ?? arkURL
        model = item?.text("model") ?? ""
        authMode = item?.text("auth_mode") ?? "bearer"
        apiKey = ""
        clearKey = false
        testResult = nil
        chatError = nil
    }

    private func clearConversation() {
        history = []
        chatInput = ""
        testResult = nil
        message = nil
    }

    private func applyAIResponse(_ resp: APIResponse, selectID: String?) {
        var obj = resp.json.objectValue ?? [:]
        obj.removeValue(forKey: "ok")
        let cid = obj.text("current_id")
        if cid != nil { obj["current_id"] = obj["current_id"] }
        ai = obj
        if let selectID {
            selectedID = selectID
            if selectID.isEmpty {
                fillForm(nil)
            } else if let c = connections.first(where: { $0.text("id") == selectID }) {
                fillForm(c)
            }
        }
    }

    private func saveConnection() async {
        guard busyKey == nil else { return }
        busyKey = "save"
        message = nil
        var conn: [String: JSONValue] = [
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)),
            "provider": .string(provider),
            "base_url": .string(baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
            "model": .string(model.trimmingCharacters(in: .whitespacesAndNewlines)),
            "auth_mode": .string(authMode),
            "api_key": .string(apiKey),
            "clear_key": .bool(clearKey)
        ]
        if !selectedID.isEmpty { conn["id"] = .string(selectedID) }
        let resp = await client.post("/api/ai", body: ["op": "save", "connection": .object(conn)], timeout: 20)
        busyKey = nil
        if resp.ok {
            let newID = resp.json["saved_id"]?.stringValue ?? selectedID
            applyAIResponse(resp, selectID: newID)
            clearConversation()
            messageOK = true
            message = L("连接已保存；保存不会联系提供商")
        } else {
            messageOK = false
            message = resp.error ?? L("保存连接失败")
        }
    }

    private func selectDefault() async {
        guard busyKey == nil, !selectedID.isEmpty else { return }
        busyKey = "select"
        message = nil
        let resp = await client.post("/api/ai", body: ["op": "select", "id": .string(selectedID)], timeout: 15)
        busyKey = nil
        if resp.ok {
            applyAIResponse(resp, selectID: selectedID)
            clearConversation()
            messageOK = true
            message = L("已设为当前语音默认模型")
        } else {
            messageOK = false
            message = resp.error ?? L("设为默认失败")
        }
    }

    private func deleteConnection() async {
        guard busyKey == nil, !selectedID.isEmpty else { return }
        busyKey = "delete"
        message = nil
        let resp = await client.post("/api/ai", body: ["op": "delete", "id": .string(selectedID)], timeout: 15)
        busyKey = nil
        if resp.ok {
            applyAIResponse(resp, selectID: "")
            clearConversation()
            messageOK = true
            message = L("连接已删除")
        } else {
            messageOK = false
            message = resp.error ?? L("删除连接失败")
        }
    }

    private func testConnection() async {
        guard let s = saved, busyKey == nil else { return }
        busyKey = "test"
        testResult = nil
        message = nil
        let resp = await client.post("/api/ai", body: [
            "op": "test", "id": .string(selectedID), "revision": s["revision"] ?? .null
        ], timeout: 70)
        busyKey = nil
        if resp.ok {
            let text = resp.json["text"]?.stringValue ?? L("连接测试成功")
            let sameID = resp.json["id"]?.stringValue == selectedID
            let sameRev = resp.json["revision"] == s["revision"]
            if sameID && sameRev {
                testResult = text
                messageOK = true
                message = L("测试成功")
            } else {
                messageOK = false
                message = L("连接已在别处更新，请刷新后重试")
                await loadAI()
            }
        } else {
            messageOK = false
            message = resp.error ?? L("测试连接失败")
        }
    }

    private func sendChat() async {
        guard let s = saved, busyKey == nil else { return }
        let content = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        busyKey = "chat"
        chatError = nil
        let recent = Array(history.suffix(8)).map { line -> [String: JSONValue] in
            ["role": .string(line.role), "content": .string(line.content)]
        }
        let newUser: [String: JSONValue] = ["role": "user", "content": .string(content)]
        let messages = recent + [newUser]
        let resp = await client.post("/api/ai", body: [
            "op": "chat", "id": .string(selectedID), "revision": s["revision"] ?? .null,
            "allow_camera": false,
            "messages": .array(messages.map { .object($0) })
        ], timeout: 70)
        busyKey = nil
        if resp.ok {
            let reply = resp.json["text"]?.stringValue ?? L("（模型没有返回文字）")
            let same = resp.json["id"]?.stringValue == selectedID
            if same {
                history.append(ChatLine(role: "user", content: content))
                history.append(ChatLine(role: "assistant", content: reply, cameraImage: resp.json["camera_image"]?.stringValue))
                if history.count > 10 { history = Array(history.suffix(10)) }
                chatInput = ""
                var warnings: [String] = []
                if let speechErr = resp.json["speech"]?.objectValue?.text("error"), !speechErr.isEmpty {
                    warnings.append(L("语音回复：%@", String(describing: speechErr)))
                }
                if let actionErr = resp.json["action"]?.objectValue?.text("error"), !actionErr.isEmpty {
                    warnings.append(L("动作工具：%@", String(describing: actionErr)))
                }
                if !warnings.isEmpty { chatError = warnings.joined(separator: "；") }
            } else {
                chatError = L("连接已在别处更新，已清空对话，请刷新后重试。")
                clearConversation()
                await loadAI()
            }
        } else {
            chatError = resp.error ?? L("AI 请求未完成")
            if resp.json["code"]?.stringValue == "stale" { clearConversation() }
        }
    }

    private func providerLabel(_ p: String?) -> String {
        switch p {
        case "doubao_ark": return L("豆包·方舟")
        case "openai_compatible": return L("OpenAI 兼容")
        case nil: return "—"
        default: return p ?? "—"
        }
    }
}

// MARK: - 麦克风输入源与自测

private struct MicrophonePanel: View {
    @EnvironmentObject var client: StudioClient
    @State private var mic: [String: JSONValue]?
    @State private var test: [String: JSONValue]?
    @State private var error: String?
    @State private var message: String?
    @State private var busyKey: String?
    @State private var passwordDenied = false
    @State private var loadedOnce = false

    private let sources: [(String, String)] = [
        ("onboard", L("板载麦克风")),
        ("external", L("外接 · J2＋J9")),
        ("both", L("板载＋外接（J2＋J9）")),
        ("bluetooth", L("蓝牙耳机"))
    ]

    var body: some View {
        StudioCard(L("麦克风输入源"), systemImage: "mic.fill") {
            if passwordDenied {
                InlineMessage(text: L("请求被后端拒绝（403）：请确认登录会话与请求校验；若后端要求网页密码请先设置。"))
            } else {
                if let error { InlineMessage(text: error) }
                if let message { Banner(kind: .ok, text: message) }
                if let mic {
                    InfoRow(label: L("当前输入源"), value: sourceLabel(mic.text("microphone_source")), systemImage: "mic")
                    if let cap = mic.text("capture_state") {
                        InfoRow(label: L("采集状态"), value: cap, systemImage: "waveform")
                    }
                    if let listening = mic["listening"]?.boolValue {
                        InfoRow(label: L("监听中"), value: listening ? L("是") : L("否"), systemImage: "ear")
                    }
                    if let level = mic.num("level") {
                        InfoRow(label: L("电平"), value: Format.fixed(level, 3), systemImage: "waveform.path.ecg")
                    }
                    if let warning = mic.text("warning"), !warning.isEmpty {
                        Banner(kind: .warn, text: warning)
                    }
                    if mic.flag("self_test") || test?.flag("self_test") == true || test?.flag("listening") == true {
                        Banner(kind: .info, text: L("自测进行中：页面每 1 秒续期 keepalive，离开页面不会自动停止，请点「停止自测」。"))
                    }
                } else if !loadedOnce {
                    Text(L("正在读取麦克风状态…")).font(.caption).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(sources, id: \.0) { source, label in
                        ActionButton(title: label, systemImage: mic?.text("microphone_source") == source ? "checkmark.circle.fill" : "mic",
                                     tint: .blue, busy: busyKey == "source-\(source)", disabled: busyKey != nil || passwordDenied) {
                            applySource(source)
                        }
                    }
                }
                HStack(spacing: 8) {
                    ActionButton(title: L("开始自测"), systemImage: "play.circle.fill", tint: .green,
                                 busy: busyKey == "test-start", disabled: busyKey != nil || passwordDenied) {
                        selfTest("start")
                    }
                    ActionButton(title: L("停止自测"), systemImage: "stop.circle.fill", tint: .orange,
                                 busy: busyKey == "test-stop", disabled: busyKey != nil || passwordDenied) {
                        selfTest("stop")
                    }
                }
                RawJSONDisclosure(title: L("麦克风状态原始 JSON"), value: mic.map { .object($0) })
                RawJSONDisclosure(title: L("自测状态原始 JSON"), value: test.map { .object($0) })
            }
        }
        .task {
            await load()
            loadedOnce = true
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                if passwordDenied { break }
                let active = (mic?.flag("self_test") == true) || (test?.flag("self_test") == true) || (test?.flag("listening") == true)
                if active {
                    let r = await client.post("/api/microphone-test", body: ["action": "keepalive"], timeout: 5)
                    if r.ok, let data = r.json["data"]?.objectValue { test = data }
                }
                if !busyKey.isNil {
                    let r = await client.get("/api/microphone", timeout: 6)
                    if r.ok, let data = r.json["data"]?.objectValue { mic = data }
                }
            }
        }
    }

    private func sourceLabel(_ s: String?) -> String {
        guard let s else { return "—" }
        return sources.first(where: { $0.0 == s })?.1 ?? s
    }

    private func load() async {
        guard !busyKey.isNil else { return }
        let r = await client.get("/api/microphone", timeout: 10)
        if r.ok {
            passwordDenied = false
            mic = r.json["data"]?.objectValue
            error = nil
        } else if r.status == 403 || r.status == 401 {
            if r.status == 403 { passwordDenied = true }
            error = r.error
        } else {
            error = r.error ?? L("读不到麦克风状态")
        }
        let t = await client.get("/api/microphone-test", timeout: 8)
        if t.ok { test = t.json["data"]?.objectValue }
    }

    private func applySource(_ source: String) {
        guard busyKey == nil else { return }
        busyKey = "source-\(source)"
        message = nil
        Task {
            let r = await client.post("/api/microphone", body: ["source": .string(source)], timeout: 30)
            busyKey = nil
            if r.ok {
                mic = r.json["data"]?.objectValue
                message = L("输入源已切换为：%@", String(describing: sourceLabel(source)))
            } else {
                if r.status == 403 && r.json["error"]?.stringValue?.contains(L("更新")) == true {
                    error = r.error
                } else {
                    error = r.error ?? L("切换输入源失败")
                }
            }
        }
    }

    private func selfTest(_ action: String) {
        guard busyKey == nil else { return }
        busyKey = "test-\(action)"
        message = nil
        Task {
            let r = await client.post("/api/microphone-test", body: ["action": .string(action)], timeout: 10)
            busyKey = nil
            if r.ok {
                test = r.json["data"]?.objectValue
                message = action == "start" ? L("自测已开始") : L("自测已停止")
            } else {
                error = r.error ?? L("自测操作失败")
            }
        }
    }
}

private extension Optional {
    var isNil: Bool { self == nil }
}

// MARK: - 语音蓝牙

private struct BluetoothDevice: Identifiable {
    let id: String
    let address: String
    let name: String
    let detail: String
}

private struct VoiceBluetoothPanel: View {
    @EnvironmentObject var client: StudioClient
    @State private var bt: [String: JSONValue]?
    @State private var error: String?
    @State private var message: String?
    @State private var passwordDenied = false
    @State private var busyKey: String?
    @State private var address = ""
    @State private var askReboot = false

    private var devices: [BluetoothDevice] {
        guard let bt else { return [] }
        let scanDevices = bt.dict("scan").list("devices").compactMap(\.objectValue)
        let topDevices = bt.list("devices").compactMap(\.objectValue)
        let list = scanDevices.isEmpty ? topDevices : scanDevices
        return list.enumerated().compactMap { index, d in
            let addr = d.text("address") ?? ""
            guard !addr.isEmpty else { return nil }
            let name = d.text("name") ?? d.text("alias") ?? L("未命名设备")
            let detail = [d.text("configured") == nil ? nil : L("已配对"), d.text("connected") == "true" ? L("已连接") : nil, d.text("rssi").map { L("信号 %@", String(describing: $0)) }].compactMap { $0 }.joined(separator: " · ")
            return BluetoothDevice(id: "\(addr)-\(index)", address: addr, name: name, detail: detail)
        }
    }

    var body: some View {
        StudioCard(L("语音蓝牙"), systemImage: "headphones") {
            if passwordDenied {
                InlineMessage(text: L("请求被后端拒绝（403）：请确认登录会话与请求校验；若后端要求网页密码请先设置。"))
            } else {
                if let error { InlineMessage(text: error) }
                if let message { Banner(kind: .ok, text: message) }
                if let bt {
                    let scan = bt.dict("scan")
                    if let configured = bt["configured"]?.objectValue, !configured.isEmpty {
                        InfoRow(label: L("已配对耳机"), value: (configured.text("name") ?? "—") + " · " + (configured.text("address") ?? "—"), systemImage: "headphones")
                    } else {
                        InfoRow(label: L("已配对耳机"), value: L("无"), systemImage: "headphones")
                    }
                    if let comp = bt["component"]?.objectValue, !comp.isEmpty {
                        InfoRow(label: L("蓝牙录音组件"), value: comp.text("state") ?? (comp.flag("ready") ? L("就绪") : L("未知")), systemImage: "puzzlepiece.extension")
                    }
                    if let waiting = bt.text("waiting"), !waiting.isEmpty {
                        InfoRow(label: L("正在等待耳机"), value: waiting, systemImage: "hourglass")
                    }
                    if scan.flag("running") {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(L("正在搜索附近蓝牙设备…")).font(.caption).foregroundStyle(.orange)
                        }
                    }
                    RawJSONDisclosure(title: L("语音蓝牙完整状态"), value: .object(bt))
                } else {
                    Text(L("正在读取语音蓝牙状态…")).font(.caption).foregroundStyle(.secondary)
                }
                LabeledTextField(label: L("耳机蓝牙地址（AA:BB:CC:DD:EE:FF）"), text: $address, placeholder: L("从下方设备列表选择或手动输入"))
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ActionButton(title: L("搜索设备"), systemImage: "magnifyingglass", tint: .blue,
                                 busy: busyKey == "scan", disabled: busyKey != nil) {
                        btAction("scan")
                    }
                    ActionButton(title: L("停止搜索"), systemImage: "stop.circle", tint: .orange,
                                 busy: busyKey == "stop-scan", disabled: busyKey != nil) {
                        btAction("stop-scan")
                    }
                    ActionButton(title: L("配对耳机"), systemImage: "link.badge.plus", tint: .indigo,
                                 busy: busyKey == "pair", disabled: busyKey != nil || address.trimmingCharacters(in: .whitespaces).isEmpty) {
                        btAction("pair", address: address)
                    }
                    ActionButton(title: L("连接耳机"), systemImage: "headphones.circle", tint: .green,
                                 busy: busyKey == "connect", disabled: busyKey != nil || address.trimmingCharacters(in: .whitespaces).isEmpty) {
                        btAction("connect", address: address)
                    }
                    ActionButton(title: L("断开耳机"), systemImage: "xmark.circle", tint: .secondary,
                                 busy: busyKey == "disconnect", disabled: busyKey != nil || address.trimmingCharacters(in: .whitespaces).isEmpty) {
                        btAction("disconnect", address: address)
                    }
                    ActionButton(title: L("忘记耳机"), systemImage: "trash", tint: .red,
                                 busy: busyKey == "forget", disabled: busyKey != nil || address.trimmingCharacters(in: .whitespaces).isEmpty) {
                        btAction("forget", address: address)
                    }
                }
                HStack(spacing: 8) {
                    ActionButton(title: L("安装蓝牙录音组件"), systemImage: "square.and.arrow.down", tint: .purple,
                                 busy: busyKey == "install-component", disabled: busyKey != nil) {
                        installComponent()
                    }
                    ActionButton(title: L("重启鸭子"), systemImage: "restart", tint: .red,
                                 disabled: busyKey != nil) {
                        askReboot = true
                    }
                }
                if !devices.isEmpty {
                    Divider()
                    Text(L("搜索到的设备")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(devices) { d in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(d.name).font(.subheadline.weight(.medium))
                                Text(d.address).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                                if !d.detail.isEmpty {
                                    Text(d.detail).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button(L("选这个")) {
                                address = d.address
                            }
                            .buttonStyle(SoftActionButtonStyle(tint: .blue))
                            .disabled(busyKey != nil)
                        }
                        Divider()
                    }
                }
            }
        }
        .task {
            await loadBT()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if Task.isCancelled { break }
                if passwordDenied { break }
                if busyKey == nil {
                    let r = await client.get("/api/voice-bluetooth", timeout: 10)
                    if r.ok, let data = r.json["data"]?.objectValue { bt = data }
                }
            }
        }
        .confirmationDialog(L("确定重启鸭子？"), isPresented: $askReboot, titleVisibility: .visible) {
            Button(L("重启鸭子"), role: .destructive) { btAction("reboot") }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("重启会断开当前连接并卸力，请先扶稳鸭子并等待约 20 秒；确认网络与电源稳定。"))
        }
    }

    private func loadBT() async {
        let r = await client.get("/api/voice-bluetooth", timeout: 12)
        if r.ok {
            passwordDenied = false
            bt = r.json["data"]?.objectValue
            error = nil
        } else if r.status == 403 {
            passwordDenied = true
            error = r.error
        } else {
            error = r.error ?? L("读不到语音蓝牙状态")
        }
    }

    private func btAction(_ action: String, address addr: String? = nil) {
        guard busyKey == nil else { return }
        let trimmed = addr?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var body: [String: JSONValue] = ["action": .string(action)]
        if !trimmed.isEmpty { body["address"] = .string(trimmed.uppercased()) }
        busyKey = action
        message = nil
        Task {
            let r = await client.post("/api/voice-bluetooth", body: .object(body), timeout: action == "scan" ? 40 : 140)
            busyKey = nil
            if r.ok {
                bt = r.json["data"]?.objectValue
                message = L("语音蓝牙操作已完成：%@", String(describing: action))
                if action == "scan" || action == "stop-scan" || action == "reboot" {
                    message = action == "reboot" ? L("已发送重启指令，等待鸭子重新上线") : L("搜索状态已更新")
                }
            } else {
                error = r.error ?? L("语音蓝牙操作失败：%@", String(describing: action))
            }
        }
    }

    private func installComponent() {
        guard busyKey == nil else { return }
        busyKey = "install-component"
        message = nil
        Task {
            let r = await client.post("/api/voice-components", body: ["action": "install"], timeout: 20)
            busyKey = nil
            if r.ok {
                message = L("已开始后台安装蓝牙录音组件，可在上方状态与日志中查看进度")
                await loadBT()
            } else {
                error = r.error ?? L("安装蓝牙录音组件失败")
            }
        }
    }
}
