import SwiftUI

/// 调参页：当前调参状态只读展示（后端 cap.can_edit 目前为 false），并支持重量表单保存到 Studio。
struct TuneView: View {
    @EnvironmentObject var client: StudioClient
    @State private var loadingBody = false
    @State private var savingBody = false
    @State private var bodySavedAt: String?
    @State private var error: String?
    @State private var totalG = ""
    @State private var trunkG = ""
    @State private var headG = ""
    @State private var legLeftG = ""
    @State private var legRightG = ""
    @State private var foot = ""
    @State private var note = ""

    private var tune: TuneSnapshot? { client.tune }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .info, text: L("调参卡（当前为只读展示）"))
                liveCard
                capCard
                bodyCard
                RawJSONDisclosure(title: L("完整 tune 快照"), value: tune.map { .object($0.raw) })
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable {
            _ = await client.refreshSession()
            await loadBody()
        }
        .onAppear { Task { await loadBody() } }
    }

    // MARK: - 当前状态

    private var liveCard: some View {
        StudioCard(L("当前调参状态"), systemImage: "dial.medium.fill", trailing: AnyView(
            Pill(text: tune?.ready == true ? L("已读到") : L("等待调参快照"), color: tune?.ready == true ? .green : .orange)
        )) {
            if let tune {
                InfoRow(label: L("读取文件"), value: tune.ready ? L("已读到本机调参文件") : L("未读到"), systemImage: "folder")
                let run = tune.run
                if !run.isEmpty {
                    InfoRow(label: L("阶段"), value: run.text("phase") ?? run.text("word") ?? "—", systemImage: "waveform.path.ecg")
                }
                let cap = tune.cap
                InfoRow(label: "can_edit", value: cap.flag("can_edit") ? L("可修改") : L("只读"), systemImage: "lock")
                if let build = cap.text("build"), !build.isEmpty {
                    InfoRow(label: L("主程序 build"), value: build, systemImage: "shippingbox")
                }
                if !tune.feel.isEmpty {
                    JSONFieldsView(object: tune.feel, title: L("手感 / 行走指标"))
                }
                if !tune.run.isEmpty {
                    JSONFieldsView(object: tune.run, title: L("运行状态"))
                }
                if !tune.models.isEmpty {
                    RawJSONDisclosure(title: L("模型槽位（models）"), value: .array(tune.models))
                }
            } else {
                EmptyHint(text: client.connection.isOpen ? L("等待调参快照（tune）…") : L("还没连上 Studio"), systemImage: "dial.medium")
            }
        }
    }

    private var capCard: some View {
        StudioCard(L("可修改性"), systemImage: "lock.fill") {
            if let cap = tune?.cap, !cap.isEmpty {
                JSONFieldsView(object: cap)
                if !cap.flag("can_edit") {
                    Banner(kind: .warn, text: L("当前为只读模式"))
                }
            }
        }
    }

    // MARK: - 重量

    private var bodyCard: some View {
        StudioCard(L("机器档案：重量（克）"), systemImage: "scalemass.fill") {
            if let error { InlineMessage(text: error) }
            if let bodySavedAt {
                Banner(kind: .ok, text: L("上次保存：%@", String(describing: bodySavedAt)))
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                LabeledTextField(label: L("整机 total_g"), text: $totalG, placeholder: L("克"), keyboard: .decimalPad)
                LabeledTextField(label: L("躯干 trunk_g"), text: $trunkG, placeholder: L("克"), keyboard: .decimalPad)
                LabeledTextField(label: L("头 head_g"), text: $headG, placeholder: L("克"), keyboard: .decimalPad)
                LabeledTextField(label: L("左腿 leg_left_g"), text: $legLeftG, placeholder: L("克"), keyboard: .decimalPad)
                LabeledTextField(label: L("右腿 leg_right_g"), text: $legRightG, placeholder: L("克"), keyboard: .decimalPad)
            }
            LabeledTextField(label: L("脚底材料 foot"), text: $foot, placeholder: L("例如 PLA / 硅胶"))
            LabeledTextField(label: L("备注 note"), text: $note, placeholder: L("最多 200 字"))
            HStack(spacing: 8) {
                ActionButton(title: L("读取已保存重量"), systemImage: "arrow.down.doc.fill", tint: .blue,
                             busy: loadingBody, disabled: loadingBody || savingBody) {
                    Task { await loadBody() }
                }
                ActionButton(title: L("保存重量到 Studio"), systemImage: "square.and.arrow.down.fill", tint: .green, prominent: true,
                             busy: savingBody, disabled: savingBody || loadingBody) {
                    Task { await saveBody() }
                }
            }
        }
    }

    // MARK: - 操作

    private func loadBody() async {
        guard !loadingBody else { return }
        loadingBody = true
        error = nil
        let result = await client.cmd("tune.op", ["op": "body"], timeout: 10)
        loadingBody = false
        guard result.ok else {
            if !result.message.contains(L("超时")) { error = result.message }
            return
        }
        let b = result.data?.objectValue ?? [:]
        totalG = text(b["total_g"])
        trunkG = text(b["trunk_g"])
        headG = text(b["head_g"])
        legLeftG = text(b["leg_left_g"])
        legRightG = text(b["leg_right_g"])
        foot = b.text("foot") ?? ""
        note = b.text("note") ?? ""
        bodySavedAt = b.text("at")
    }

    private func saveBody() async {
        guard !savingBody else { return }
        savingBody = true
        error = nil
        var body: [String: JSONValue] = [:]
        body["total_g"] = value(totalG)
        body["trunk_g"] = value(trunkG)
        body["head_g"] = value(headG)
        body["leg_left_g"] = value(legLeftG)
        body["leg_right_g"] = value(legRightG)
        body["foot"] = foot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .null : .string(foot.trimmingCharacters(in: .whitespacesAndNewlines))
        body["note"] = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .null : .string(note.trimmingCharacters(in: .whitespacesAndNewlines))
        let result = await client.cmd("tune.op", ["op": "save_body", "body": .object(body)], timeout: 12)
        savingBody = false
        if result.ok {
            if let data = result.data?.objectValue { bodySavedAt = data.text("at") ?? L("刚刚") }
            client.notify(L("重量已保存到 Studio"))
        } else {
            error = result.message
            client.notifyResult(result)
        }
    }

    private func text(_ v: JSONValue?) -> String {
        guard let v, !v.isNull else { return "" }
        if let s = v.stringValue { return s }
        if let n = v.doubleValue { return n.rounded() == n ? String(Int(n)) : String(n) }
        return ""
    }

    private func value(_ s: String) -> JSONValue {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .null }
        if let n = Double(trimmed) { return .number(n) }
        return .string(trimmed)
    }
}
