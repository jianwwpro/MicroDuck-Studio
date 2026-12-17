import SwiftUI

/// 手柄按键页（/api/pad-keys）：查看/保存按键映射、恢复出厂、按键测试，并在页面打开期间续期按键测试。
/// 说明：像官方网页那样在图上拖拽改键的可视化编辑在本 iOS 版中为 partial，改用原始配置 JSON 编辑 + 官方校验。
struct PadKeysView: View {
    @EnvironmentObject var client: StudioClient
    @State private var view: [String: JSONValue]?
    @State private var loading = false
    @State private var loadError: String?
    @State private var busyKey: String?
    @State private var message: String?
    @State private var messageOK = true
    @State private var configText = "{}"
    @State private var configLoaded = false
    @State private var testing = true
    @State private var rawArgs = "{\n  \"op\": \"save\",\n  \"config\": null\n}"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .warn, text: L("改键 / 按键测试会接管手柄按键"),
                       detail: L("按键测试开启时按手柄上的键不会让鸭子动（Select 仍会卸力），但手柄仍可能被用于其它操作；请在鸭子站好、周围无障碍时测试。页面关闭时会自动关闭测试。"))
                statusCard
                configCard
                pressedCard
                RawCommandCard(title: L("按键设置原始请求（/api/pad-keys）"),
                               hint: L("支持 {op:\"test\", on:true|false}、{op:\"save\", config:<配置对象或 null>}、{op:\"default\"}。"),
                               buttonTitle: L("发送 /api/pad-keys"), text: $rawArgs) { json in
                    let resp = await client.post("/api/pad-keys", body: json, timeout: 20)
                    if resp.ok, let data = resp.json["data"]?.objectValue {
                        await MainActor.run {
                            view = data
                            applyConfigText(data)
                        }
                    }
                    if resp.ok {
                        return CommandResult(ok: true, reason: L("按键设置请求已完成"), error: nil, data: resp.data, raw: resp.json)
                    }
                    return CommandResult(ok: false, reason: resp.error, error: resp.error, data: nil, raw: resp.json)
                }
                RawJSONDisclosure(title: L("按键设置完整快照"), value: view.map { .object($0) })
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await load() }
        .task {
            await load()
            await watchLoop()
        }
        .onDisappear {
            Task {
                _ = await client.post("/api/pad-keys", body: ["op": "test", "on": false], timeout: 5)
            }
        }
    }

    // MARK: - 状态

    private var statusCard: some View {
        StudioCard(L("按键设置状态"), systemImage: "keyboard.fill", trailing: AnyView(
            Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                .disabled(loading)
        )) {
            if loading && view == nil { CenteredProgress(text: L("正在读取按键设置…")) }
            if let loadError { InlineMessage(text: loadError) }
            if let message { Banner(kind: messageOK ? .ok : .error, text: message) }
            if let v = view {
                InfoRow(label: L("后端支持"), value: v.flag("supported") ? L("可用") : L("不可用"), systemImage: "checkmark.shield")
                InfoRow(label: L("多键功能"), value: v.flag("multi_key") ? L("支持") : L("旧版（会整理重复绑定）"), systemImage: "square.stack.3d.up")
                if let source = v.dict("effective").text("source") {
                    InfoRow(label: L("生效来源"), value: source, systemImage: "doc.text")
                }
                if let path = v.dict("file").text("path") {
                    InfoRow(label: L("设置文件"), value: path, systemImage: "folder", monospaced: true)
                }
                HStack(spacing: 8) {
                    ActionButton(title: testing ? L("关闭按键测试") : L("开启按键测试"),
                                 systemImage: testing ? "stop.circle.fill" : "record.circle",
                                 tint: testing ? .orange : .green, busy: busyKey == "test",
                                 disabled: busyKey != nil) {
                        setTest(!testing)
                    }
                    ActionButton(title: L("恢复出厂默认"), systemImage: "arrow.counterclockwise", tint: .red,
                                 busy: busyKey == "default", disabled: busyKey != nil) {
                        restoreDefault()
                    }
                }
            } else if !loading {
                EmptyHint(text: client.connection.isOpen ? L("读不到按键设置（台架模式可能没有此功能）") : L("还没连上 Studio"), systemImage: "keyboard")
            }
        }
    }

    // MARK: - 配置编辑

    private var configCard: some View {
        StudioCard(L("按键映射配置（JSON）"), systemImage: "square.and.pencil") {
            if let v = view {
                let effective = v.dict("effective")["config"]?.objectValue ?? v.dict("file")["config"]?.objectValue
                if let effective {
                    RawJSONDisclosure(title: L("当前生效配置"), value: .object(effective))
                }
                TextEditor(text: $configText)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 180)
                    .padding(6)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack(spacing: 8) {
                    ActionButton(title: L("从当前配置重新载入"), systemImage: "arrow.down.doc", tint: .blue,
                                 disabled: busyKey != nil || !testing) {
                        applyConfigText(view ?? [:])
                        messageOK = true
                        message = L("已重新载入当前配置")
                    }
                    ActionButton(title: L("保存配置"), systemImage: "square.and.arrow.down.fill", tint: .green, prominent: true,
                                 busy: busyKey == "save", disabled: busyKey != nil) {
                        saveConfig()
                    }
                }
                Button(L("清空保存的配置（回到出厂默认）")) { saveConfigNull() }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.red)
                    .disabled(busyKey != nil)
            } else {
                Text(L("等待按键设置…")).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 实时按键

    private var pressedCard: some View {
        StudioCard(L("手柄实时按键"), systemImage: "gamecontroller.fill") {
            if let pad = client.pad {
                let buttons = pad.buttons
                let axes = pad.axes
                if buttons.isEmpty && axes.isEmpty {
                    Text(L("暂无手柄实时数据")).foregroundStyle(.secondary)
                } else {
                    let pressed = buttons.filter { $0.value.truthy }.keys.sorted()
                    InfoRow(label: L("按下的键"), value: pressed.isEmpty ? L("无") : pressed.joined(separator: "、"), systemImage: "button.horizontal.top.press")
                    if !axes.isEmpty {
                        JSONFieldsView(object: axes, title: L("摇杆轴"))
                    }
                    RawJSONDisclosure(title: L("手柄 live 原始数据"), value: .object(pad.raw))
                }
                if let name = pad.deviceName {
                    InfoRow(label: L("手柄"), value: name, systemImage: "gamecontroller")
                }
            } else {
                Text(L("等待手柄数据…")).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 操作

    private func load() async {
        guard !loading else { return }
        loading = true
        let resp = await client.get("/api/pad-keys", timeout: 10)
        loading = false
        if resp.ok, let data = resp.json["data"]?.objectValue {
            view = data
            loadError = nil
            if !configLoaded {
                applyConfigText(data)
                configLoaded = true
            }
        } else if view == nil {
            loadError = resp.error ?? L("读不到按键设置")
        }
    }

    private func applyConfigText(_ v: [String: JSONValue]) {
        let cfg = v.dict("effective")["config"] ?? v.dict("file")["config"] ?? v["factory"] ?? .object([:])
        configText = cfg.encodedString(pretty: true)
    }

    /// 页面打开期间：每秒续期按键测试，每 2 秒 pad.op watch，每 3 秒刷新状态。
    private func watchLoop() async {
        var tick = 0
        while !Task.isCancelled {
            if testing {
                let resp = await client.post("/api/pad-keys", body: ["op": "test", "on": true], timeout: 5)
                if resp.ok, let data = resp.json["data"]?.objectValue, tick == 0 {
                    await MainActor.run { view = data }
                }
            }
            if tick % 2 == 0 {
                _ = await client.cmd("pad.op", ["op": "watch"], timeout: 5)
            }
            if tick > 0, tick % 3 == 0 {
                let resp = await client.get("/api/pad-keys", timeout: 8)
                if resp.ok, let data = resp.json["data"]?.objectValue {
                    await MainActor.run { view = data }
                }
            }
            tick += 1
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    private func setTest(_ on: Bool) {
        guard busyKey == nil else { return }
        busyKey = "test"
        Task {
            let resp = await client.post("/api/pad-keys", body: ["op": "test", "on": .bool(on)], timeout: 10)
            busyKey = nil
            if resp.ok {
                testing = on
                if let data = resp.json["data"]?.objectValue { view = data }
                messageOK = true
                message = on ? L("按键测试已开启（鸭子不会响应动作用键）") : L("按键测试已关闭")
            } else {
                messageOK = false
                message = resp.error ?? L("按键测试切换失败")
            }
        }
    }

    private func restoreDefault() {
        guard busyKey == nil else { return }
        busyKey = "default"
        message = nil
        Task {
            let resp = await client.post("/api/pad-keys", body: ["op": "default"], timeout: 20)
            busyKey = nil
            if resp.ok, let data = resp.json["data"]?.objectValue {
                view = data
                applyConfigText(data)
                messageOK = true
                message = (resp.json["applied"]?.truthy ?? false) ? L("已恢复出厂默认，手柄已应用") : L("已恢复出厂默认，等手柄服务读到（1 秒内）")
            } else {
                messageOK = false
                message = L("没恢复成：%@", String(describing: resp.error ?? L("后端拒绝")))
            }
        }
    }

    private func saveConfig() {
        guard busyKey == nil else { return }
        let parsed = JSONValue.parse(configText)
        guard let obj = parsed.objectValue else {
            messageOK = false
            message = L("配置不是有效的 JSON 对象")
            return
        }
        busyKey = "save"
        message = nil
        Task {
            let resp = await client.post("/api/pad-keys", body: ["op": "save", "config": .object(obj)], timeout: 20)
            busyKey = nil
            if resp.ok, let data = resp.json["data"]?.objectValue {
                view = data
                applyConfigText(data)
                messageOK = true
                message = L("配置已保存") + ((resp.json["applied"]?.truthy ?? false) ? L("，手柄已经按新的走") : L("，等手柄服务读到（1 秒内）"))
            } else {
                messageOK = false
                message = L("没存成：%@", String(describing: resp.error ?? L("后端拒绝")))
            }
        }
    }

    private func saveConfigNull() {
        guard busyKey == nil else { return }
        busyKey = "save"
        message = nil
        Task {
            let resp = await client.post("/api/pad-keys", body: ["op": "save", "config": .null], timeout: 20)
            busyKey = nil
            if resp.ok, let data = resp.json["data"]?.objectValue {
                view = data
                applyConfigText(data)
                messageOK = true
                message = L("已清空保存的配置，恢复到出厂映射")
            } else {
                messageOK = false
                message = L("没清成：%@", String(describing: resp.error ?? L("后端拒绝")))
            }
        }
    }
}
