import SwiftUI

/// 玩法页：追激光、跟随、自主、合唱、东张西望等开关与每段设置（/api/play）。
/// 开关里追激光 / 跟随 / 自主 / 合唱走 `pad.op`（与官方网页、手柄一致），其余设置走 `/api/play`。
struct PlayView: View {
    @EnvironmentObject var client: StudioClient
    @State private var view: [String: JSONValue]?
    @State private var loading = false
    @State private var loadError: String?
    @State private var busyKey: String?
    @State private var message: String?
    @State private var messageOK = true
    @State private var rawArgs = "{\n  \"section\": \"idle\",\n  \"values\": {}\n}"

    private let sectionOrder = ["laser", "follow", "autonomous", "idle", "chorale", "camera_ae"]
    private let sectionTitles = [
        "laser": L("追激光"),
        "follow": L("跟随"),
        "autonomous": L("自主"),
        "idle": L("东张西望（小习惯）"),
        "chorale": L("合唱"),
        "camera_ae": L("摄像头自动曝光")
    ]
    private let switchOrder: [(String, String)] = [
        ("laser_track", L("追激光")),
        ("follow", L("跟随")),
        ("autonomous", L("自主")),
        ("chorale_accept", L("允许合唱")),
        ("chorale", L("合唱开始 / 停止")),
        ("idle", L("东张西望"))
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .warn, text: L("玩法开关会让真实机器人运动"),
                       detail: L("打开追激光 / 自主 / 跟随前请先按 Start 站好并确保周围空间与地面安全；右上角「卸力」始终可用。重启鸭子后追激光 / 自主 / 合唱会回到关闭。"))
                switchesCard
                settingsCard
                RawCommandCard(title: L("玩法原始请求（/api/play）"),
                               hint: L("POST /api/play {section, values}：section 可为 laser / follow / autonomous / idle / chorale / camera_ae。values 为空对象表示把这一段恢复默认。"),
                               buttonTitle: L("发送 /api/play"), text: $rawArgs) { json in
                    let resp = await client.post("/api/play", body: json, timeout: 30)
                    if resp.ok, let data = resp.json["data"]?.objectValue {
                        await MainActor.run { view = data }
                    }
                    if resp.ok {
                        return CommandResult(ok: true, reason: L("玩法设置已保存"), error: nil, data: resp.data, raw: resp.json)
                    }
                    return CommandResult(ok: false, reason: resp.error, error: resp.error, data: nil, raw: resp.json)
                }
                RawJSONDisclosure(title: L("玩法完整快照（/api/play）"), value: view.map { .object($0) })
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await load(showSpinner: false) }
        .task { await load(showSpinner: true) }
    }

    // MARK: - 开关

    private var switchesCard: some View {
        StudioCard(L("玩法开关"), systemImage: "switch.2", trailing: AnyView(
            Button { Task { await load(showSpinner: false) } } label: { Image(systemName: "arrow.clockwise") }
                .disabled(loading)
        )) {
            if loading && view == nil { CenteredProgress(text: L("正在读取玩法状态…")) }
            if let loadError { InlineMessage(text: loadError) }
            if let message { Banner(kind: messageOK ? .ok : .error, text: message) }
            if let v = view {
                InfoRow(label: L("主程序 build"), value: v.text("build") ?? client.state?.build ?? "—", systemImage: "shippingbox")
                if let err = v.text("config_error"), !err.isEmpty { InlineMessage(text: err) }
                let sw = v.dict("switches")
                ForEach(switchOrder, id: \.0) { key, label in
                    switchRow(key: key, label: label, value: sw[key]?.boolValue, features: v.dict("features"))
                }
            } else if !loading {
                EmptyHint(text: client.connection.isOpen ? L("还没读到玩法状态（台架模式或后端未开启）") : L("还没连上 Studio"), systemImage: "switch.2")
            }
        }
    }

    private func switchRow(key: String, label: String, value: Bool?, features: [String: JSONValue]) -> some View {
        let on = value ?? false
        let known = value != nil
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.subheadline.weight(.medium))
                Text(known ? (on ? L("已开启") : L("关闭")) : L("未知（主程序未回答）"))
                    .font(.caption2).foregroundStyle(known ? Color.secondary : Color.orange)
            }
            Spacer()
            if !known { Pill(text: L("未知"), color: .secondary) }
            ActionButton(title: on ? L("关闭") : L("打开"), systemImage: on ? "stop.circle" : "play.circle",
                         tint: on ? .orange : .green, busy: busyKey == "sw-\(key)",
                         disabled: busyKey != nil || !client.connection.isOpen) {
                toggleSwitch(key, on: on)
            }
            .frame(width: 96)
        }
    }

    // MARK: - 分段设置

    private var settingsCard: some View {
        StudioCard(L("每段设置"), systemImage: "slider.horizontal.3") {
            if let v = view {
                let sections = v.dict("sections")
                let features = v.dict("features")
                if sections.isEmpty {
                    Text(L("暂无可调整设置")).foregroundStyle(.secondary)
                } else {
                    ForEach(sectionOrder.filter { sections[$0] != nil }, id: \.self) { section in
                        if let sv = sections[section]?.objectValue {
                            PlaySectionEditor(section: section,
                                              title: sectionTitles[section] ?? section,
                                              sv: sv,
                                              features: features,
                                              busyKey: $busyKey,
                                              message: $message,
                                              messageOK: $messageOK) { updated in
                                view = updated
                            }
                            Divider()
                        }
                    }
                }
            } else {
                Text(L("等待玩法状态…")).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 操作

    private func load(showSpinner: Bool) async {
        guard !loading else { return }
        loading = true
        if showSpinner { loadError = nil }
        let resp = await client.get("/api/play", timeout: 12)
        loading = false
        if resp.ok, let data = resp.json["data"]?.objectValue {
            view = data
            loadError = nil
        } else if view == nil {
            loadError = resp.error ?? L("读不到玩法设置")
        }
    }

    private func toggleSwitch(_ key: String, on: Bool) {
        guard busyKey == nil else { return }
        busyKey = "sw-\(key)"
        message = nil
        Task {
            if key == "idle" {
                let resp = await client.post("/api/play", body: [
                    "section": "idle",
                    "values": .object(["enabled": .bool(!on)])
                ], timeout: 30)
                if resp.ok, let data = resp.json["data"]?.objectValue {
                    view = data
                    messageOK = true
                    message = on ? L("东张西望已关") : L("东张西望已开")
                } else {
                    messageOK = false
                    message = resp.error ?? L("开关没改成")
                }
            } else {
                let r = await client.padOp(key, ["on": .bool(!on)], timeout: 20)
                if r.ok {
                    messageOK = true
                    message = on ? L("%@ 已关", String(describing: key)) : L("%@ 已开", String(describing: key))
                    await load(showSpinner: false)
                } else {
                    messageOK = false
                    message = L("开关没改成：%@", String(describing: r.message))
                    client.notifyResult(r)
                }
            }
            busyKey = nil
        }
    }
}

// MARK: - 分段编辑

private struct PlaySectionEditor: View {
    @EnvironmentObject var client: StudioClient
    let section: String
    let title: String
    let sv: [String: JSONValue]
    let features: [String: JSONValue]
    @Binding var busyKey: String?
    @Binding var message: String?
    @Binding var messageOK: Bool
    let onUpdated: ([String: JSONValue]) -> Void

    @State private var text: String
    @State private var showRaw = false

    init(section: String, title: String, sv: [String: JSONValue], features: [String: JSONValue],
         busyKey: Binding<String?>, message: Binding<String?>, messageOK: Binding<Bool>,
         onUpdated: @escaping ([String: JSONValue]) -> Void) {
        self.section = section
        self.title = title
        self.sv = sv
        self.features = features
        _busyKey = busyKey
        _message = message
        _messageOK = messageOK
        self.onUpdated = onUpdated
        let values = sv["values"]?.objectValue ?? [:]
        _text = State(initialValue: JSONValue.object(values).encodedString(pretty: true))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(section).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                Spacer()
                if sv.flag("live") { Pill(text: L("马上生效"), color: .green) }
                if !sv.dict("written").isEmpty { Pill(text: L("已改过"), color: .orange) }
            }
            if let custom = sv.text("customized"), !custom.isEmpty {
                Banner(kind: .warn, text: custom)
            }
            if let values = sv["values"]?.objectValue, !values.isEmpty {
                JSONFieldsView(object: values, title: L("当前值"))
            }
            Button {
                showRaw.toggle()
            } label: {
                Label(showRaw ? L("收起 JSON 编辑") : L("编辑这一段（JSON）"), systemImage: "curlybraces")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.blue)
            if showRaw {
                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 100)
                    .padding(6)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack(spacing: 8) {
                    ActionButton(title: L("保存这一段"), systemImage: "square.and.arrow.down.fill", tint: .blue,
                                 prominent: true, busy: busyKey == "save-\(section)", disabled: busyKey != nil) {
                        saveValues()
                    }
                    ActionButton(title: L("恢复默认"), systemImage: "arrow.uturn.backward", tint: .orange,
                                 busy: busyKey == "reset-\(section)", disabled: busyKey != nil) {
                        resetSection()
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func saveValues() {
        guard busyKey == nil else { return }
        let parsed = JSONValue.parse(text)
        guard let obj = parsed.objectValue else {
            messageOK = false
            message = L("「%@」的 values 不是有效 JSON 对象", String(describing: title))
            return
        }
        busyKey = "save-\(section)"
        message = nil
        Task {
            let resp = await client.post("/api/play", body: [
                "section": .string(section), "values": .object(obj)
            ], timeout: 30)
            busyKey = nil
            if resp.ok, let data = resp.json["data"]?.objectValue {
                onUpdated(data)
                messageOK = true
                message = L("「%@」已保存", String(describing: title)) + ((resp.json["changed"]?.truthy ?? false) ? L("，主程序已更新") : "")
            } else {
                messageOK = false
                message = L("「%@」没保存：%@", String(describing: title), String(describing: resp.error ?? L("后端拒绝")))
            }
        }
    }

    private func resetSection() {
        guard busyKey == nil else { return }
        busyKey = "reset-\(section)"
        message = nil
        var values: [String: JSONValue] = [:]
        if let keep = sv.dict("values")["enabled"]?.boolValue,
           section == "follow" || section == "idle" {
            values["enabled"] = .bool(keep)
        }
        Task {
            let resp = await client.post("/api/play", body: [
                "section": .string(section), "values": .object(values)
            ], timeout: 30)
            busyKey = nil
            if resp.ok, let data = resp.json["data"]?.objectValue {
                onUpdated(data)
                messageOK = true
                message = L("「%@」已恢复默认", String(describing: title))
            } else {
                messageOK = false
                message = L("「%@」没恢复成：%@", String(describing: title), String(describing: resp.error ?? L("后端拒绝")))
            }
        }
    }
}
