import SwiftUI

/// 动作页：官方模型库里的单次技能（pad.op skill）、手动动作 / 情绪、更多动作（倒立 / 跳）的停止与 P 调节。
struct ActionsView: View {
    @EnvironmentObject var client: StudioClient
    @State private var view: [String: JSONValue]?
    @State private var moreMotions: [String: JSONValue]?
    @State private var loadError: String?
    @State private var loading = false
    @State private var busyKey: String?
    @State private var rawArgs = "{\n  \"op\": \"action_install\",\n  \"id\": \"\"\n}"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .warn, text: L("动作会让真实机器人运动，请先扶稳并确认周围空间"))
                overviewCard
                skillsCard
                moreMotionsCard
                RawJSONDisclosure(title: L("模型库快照（/api/models）"), value: view.map { .object($0) })
                RawCommandCard(title: L("动作原始指令"), hint: L("直接调用 /api/models/op，例如 bind、unbind、reset_bindings、action_install、action_uninstall。"),
                               buttonTitle: L("发送 /api/models/op"), text: $rawArgs) { json in
                    let resp = await client.post("/api/models/op", body: json, timeout: 60)
                    if resp.ok, let data = resp.json["data"]?.objectValue {
                        await MainActor.run { view = data }
                    }
                    return commandResult(from: resp)
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await load() }
        .task {
            await load()
            await loadMoreMotions()
        }
    }

    // MARK: - 总览

    private var overviewCard: some View {
        StudioCard(L("动作库"), systemImage: "figure.play", trailing: AnyView(
            Button { Task { await load(); await loadMoreMotions() } } label: {
                Image(systemName: "arrow.clockwise")
            }.disabled(loading)
        )) {
            if loading && view == nil { CenteredProgress(text: L("正在读取动作与模型库…")) }
            if let loadError { InlineMessage(text: loadError) }
            if let view {
                let cap = view.dict("capabilities")
                InfoRow(label: L("当前配套驱动"), value: client.state?.build ?? "—", systemImage: "shippingbox")
                InfoRow(label: L("已加载技能"), value: L("%@ 个", String(describing: (view.list("loaded_skills")).compactMap(\.stringValue).count)), systemImage: "checkmark.seal")
                InfoRow(label: L("导入动作"), value: view.flag("actions") || !(cap.text("reason")?.isEmpty ?? true) ? (cap.flag("import") ? L("可用") : (cap.text("reason") ?? L("不可用"))) : (cap.flag("import") ? L("可用") : L("见模型能力")), systemImage: "square.and.arrow.down")
                if let reason = cap.text("reason"), !reason.isEmpty {
                    Banner(kind: .warn, text: reason)
                }
                if let err = view.text("error"), !err.isEmpty {
                    InlineMessage(text: err)
                }
            } else if !loading {
                EmptyHint(text: L("还没读到动作库"), systemImage: "figure.play")
            }
        }
    }

    private struct SkillItem: Identifiable {
        let id: String
        let name: String
        let skill: String
        let ready: Bool
        let kind: String
        let detail: String
    }

    private var skillItems: [SkillItem] {
        guard let view else { return [] }
        var out: [SkillItem] = []
        let loaded = Set(view.list("loaded_skills").compactMap(\.stringValue))
        let durations = view.dict("skill_durations")
        for value in view.list("actions") {
            guard let a = value.objectValue, let skill = a.text("skill") else { continue }
            let name = a.text("name") ?? skill
            let state = a.text("state") ?? ""
            let ready = state == "loaded"
            let duration = durations.num(skill).map { L("约 %@ 秒", String(describing: Format.fixed($0, 1))) } ?? ""
            out.append(SkillItem(id: "action-\(a.text("id") ?? skill)", name: name, skill: skill, ready: ready,
                                 kind: a.flag("loaded") ? L("官方动作") : L("导入动作"),
                                 detail: [duration, ready ? L("已加载") : L("未加载/未装上")].filter { !$0.isEmpty }.joined(separator: " · ")))
        }
        for value in view.list("manual_actions") {
            guard let m = value.objectValue, let skill = m.text("skill") else { continue }
            let ready = loaded.contains(skill) || m.text("state") == "loaded"
            out.append(SkillItem(id: "manual-\(m.text("name") ?? skill)", name: m.text("name") ?? skill, skill: skill,
                                 ready: ready, kind: L("手动动作"), detail: ready ? L("已加载") : L("主程序未加载")))
        }
        // 固定内置动作即使不在 actions 里也给出入口；后端会以自己的姿态判断为准。
        let builtins: [(String, String, String)] = [
            ("roulade", L("前滚翻"), L("翻完自动回正（需要足够空间）")),
            ("ground_pick", L("捡东西"), L("低头用嘴/头捡东西")),
            ("kick_left", L("踢左脚"), L("单脚踢")),
            ("kick_right", L("踢右脚"), L("单脚踢")),
        ]
        let existing = Set(out.map(\.skill))
        for b in builtins where !existing.contains(b.0) {
            out.append(SkillItem(id: "builtin-\(b.0)", name: b.1, skill: b.0, ready: true,
                                 kind: L("出厂技能"), detail: b.2))
        }
        return out
    }

    private var skillsCard: some View {
        StudioCard(L("做一次动作"), systemImage: "sparkles") {
            let items = skillItems
            if items.isEmpty {
                EmptyHint(text: L("没有可用动作。先确认模型库已加载。"), systemImage: "tray")
            } else {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        Text(item.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        Pill(text: item.ready ? L("可执行") : L("不可用"), color: item.ready ? .green : .orange)
                        Button {
                            play(item)
                        } label: {
                            if busyKey == item.id { ProgressView().controlSize(.small) }
                            else { Image(systemName: "play.fill") }
                        }
                        .buttonStyle(SoftActionButtonStyle(tint: .blue))
                        .disabled(!item.ready || busyKey != nil || !client.connection.isOpen)
                        .accessibilityLabel(L("让鸭子做 %@", String(describing: item.name)))
                    }
                    Divider()
                }
            }
        }
    }

    // MARK: - 更多动作

    private var moreMotionsCard: some View {
        StudioCard(L("更多动作：倒立 / 跳"), systemImage: "figure.gymnastics") {
            HStack(spacing: 8) {
                ActionButton(title: L("停止倒立/跳并回站姿"), systemImage: "stop.circle.fill", tint: .orange, prominent: true,
                             busy: busyKey == "more-stop", disabled: busyKey != nil) {
                    run("more-stop") {
                        let r = await client.post("/api/more-motions", body: ["op": "stop"], timeout: 8)
                        if let data = r.json["data"]?.objectValue { moreMotions = data }
                        return commandResult(from: r)
                    }
                }
                ActionButton(title: L("刷新更多动作状态"), systemImage: "arrow.clockwise", tint: .blue,
                             busy: busyKey == "more-load", disabled: busyKey != nil) {
                    Task { await loadMoreMotions() }
                }
            }
            let items = morePacketItems
            if !items.isEmpty {
                ForEach(items) { pack in
                    HStack(spacing: 8) {
                        Text(pack.name).font(.subheadline.weight(.medium))
                        Spacer()
                        Stepper("P \(Int(pack.kp))", value: Binding(
                            get: { Int(pack.kp.rounded()) },
                            set: { newValue in setKp(key: pack.key, p: newValue) }
                        ), in: 1...32, step: 1)
                        .font(.caption)
                        .disabled(busyKey != nil)
                    }
                    Divider()
                }
            }
        }
    }

    private struct MorePack: Identifiable {
        let id: String
        let key: String
        let name: String
        let detail: String
        let kp: Double
    }

    private var morePacketItems: [MorePack] {
        guard let more = moreMotions else { return [] }
        let candidates = more.list("motions") + more.list("packs") + more.list("items")
        return candidates.enumerated().compactMap { index, value in
            guard let o = value.objectValue else { return nil }
            let key = o.text("key") ?? o.text("name") ?? o.text("id") ?? "motion-\(index)"
            let name = o.text("label") ?? o.text("name") ?? key
            let detail = o.text("desc") ?? o.text("description") ?? o.text("why") ?? ""
            let kp = o.num("p") ?? o.num("kp") ?? o.dict("servo").num("p") ?? 16
            return MorePack(id: key, key: key, name: name, detail: detail, kp: kp)
        }
    }

    // MARK: - 数据

    private func load() async {
        guard !loading else { return }
        loading = true
        let resp = await client.get("/api/models", timeout: 10)
        loading = false
        if resp.ok, let data = resp.json["data"]?.objectValue {
            view = data
            loadError = nil
        } else {
            loadError = resp.error ?? L("读不到动作与模型库")
        }
    }

    private func loadMoreMotions() async {
        guard busyKey == nil else { return }
        busyKey = "more-load"
        let resp = await client.get("/api/more-motions", timeout: 8)
        busyKey = nil
        if resp.ok, let data = resp.json["data"]?.objectValue {
            moreMotions = data
        } else {
            moreMotions = nil
        }
    }

    private func play(_ item: SkillItem) {
        guard busyKey == nil else { return }
        busyKey = item.id
        Task {
            let r = await client.padOp("skill", ["name": .string(item.skill)], timeout: 20)
            busyKey = nil
            client.notifyResult(r, success: L("鸭子在做「%@」", String(describing: item.name)))
        }
    }

    private func setKp(key: String, p: Int) {
        guard busyKey == nil else { return }
        busyKey = "kp-\(key)"
        Task {
            let r = await client.post("/api/more-motions", body: ["op": "kp", "key": .string(key), "p": .number(Double(p))], timeout: 70)
            busyKey = nil
            if let data = r.json["data"]?.objectValue { moreMotions = data }
            client.notifyResult(commandResult(from: r))
        }
    }

    private func run(_ key: String, _ work: @escaping () async -> CommandResult) {
        guard busyKey == nil else { return }
        busyKey = key
        Task {
            let r = await work()
            busyKey = nil
            client.notifyResult(r)
        }
    }

    private func commandResult(from resp: APIResponse) -> CommandResult {
        if resp.ok {
            return CommandResult(ok: true, reason: nil, error: nil, data: resp.json["data"], raw: resp.json)
        }
        return CommandResult(ok: false, reason: resp.error, error: resp.error, data: nil, raw: resp.json)
    }
}
