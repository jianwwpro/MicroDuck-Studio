import SwiftUI
import UniformTypeIdentifiers

/// 模型库：槽位、模型文件、按键绑定、导入部署包 / 单动作 ONNX，以及官方 /api/models/op 全部操作。
struct ModelsView: View {
    @EnvironmentObject var client: StudioClient
    @State private var view: [String: JSONValue]?
    @State private var loading = false
    @State private var loadError: String?
    @State private var busyKey: String?
    @State private var message: String?
    @State private var messageOK = true
    @State private var showImporter = false
    @State private var importKind = "package"
    @State private var importName = ""
    @State private var importing = false
    @State private var renameID: String?
    @State private var renameText = ""
    @State private var rawArgs = "{\n  \"op\": \"rename\",\n  \"id\": \"\",\n  \"name\": \"\"\n}"

    private var cap: [String: JSONValue] { view?.dict("capabilities") ?? [:] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .warn, text: L("换模型会改变鸭子的走路和动作"),
                       detail: L("修改模型 / 绑定前请确认鸭子已回站姿且卸力。导入与选择不会自动让鸭子开始动作；删除或覆盖前请核对当前用途。"))
                headerCard
                slotsCard
                actionsCard
                bindingsCard
                itemsCard
                importCard
                RawCommandCard(title: L("模型管理原始指令（/api/models/op）"),
                               hint: L("官方支持 op: rename / select / restore / delete / bind / unbind / reset_bindings / action_install / action_uninstall。select 与 restore 需带 slot；bind 带 button 与 slot 或 skill；unbind 带 button。"),
                               buttonTitle: L("发送 /api/models/op"), text: $rawArgs) { json in
                    await sendRawOp(json)
                }
                RawJSONDisclosure(title: L("模型库完整快照（/api/models）"), value: view.map { .object($0) })
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await load() }
        .task { await load() }
        .onChange(of: client.connection) { _, newValue in
            if newValue == .open { Task { await load() } }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            handleImport(result)
        }
    }

    // MARK: - 头部

    private var headerCard: some View {
        StudioCard(L("模型库"), systemImage: "cube.transparent.fill", trailing: AnyView(
            Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                .disabled(loading)
        )) {
            if loading && view == nil { CenteredProgress(text: L("正在读取模型库…")) }
            if let loadError { InlineMessage(text: loadError) }
            if let err = view?.text("error"), !err.isEmpty { InlineMessage(text: err) }
            if let msg = message { Banner(kind: messageOK ? .ok : .error, text: msg) }
            if let v = view {
                InfoRow(label: L("主程序 build"), value: v.text("build") ?? client.state?.build ?? "—", systemImage: "shippingbox")
                InfoRow(label: L("已加载动作"), value: L("%@ 个", String(describing: v.list("loaded_skills").count)), systemImage: "checkmark.seal")
                InfoRow(label: L("模型文件"), value: L("%@ 个", String(describing: v.list("items").count)), systemImage: "folder")
                InfoRow(label: L("单动作"), value: L("%@ 个（上限 %@）", String(describing: v.list("actions").count + v.list("manual_actions").count), String(describing: v.int("action_limit") ?? 0)), systemImage: "figure.play")
                if let reason = cap.text("reason"), !reason.isEmpty {
                    Banner(kind: .warn, text: reason)
                }
                if let ir = cap.text("import_reason"), !ir.isEmpty {
                    Banner(kind: .warn, text: L("暂时不能导入：%@", String(describing: ir)))
                }
            } else if !loading {
                EmptyHint(text: client.connection.isOpen ? L("还没读到模型库（当前模式可能未开启模型管理）") : L("还没连上 Studio"), systemImage: "cube.transparent")
            }
        }
    }

    // MARK: - 槽位

    private var slotsCard: some View {
        StudioCard(L("运行槽位"), systemImage: "square.stack.3d.up.fill") {
            let slots = view?.list("slots").compactMap(\.objectValue) ?? []
            if slots.isEmpty {
                Text(L("暂无槽位")).foregroundStyle(.secondary)
            } else {
                ForEach(Array(slots.enumerated()), id: \.offset) { _, slot in
                    let modelID = slot.text("model_id")
                    let defaultID = slot.text("default_id")
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(slot.text("label") ?? slot.text("slot") ?? "—").font(.subheadline.weight(.semibold))
                            Text(slot.text("slot") ?? "").font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                            Spacer()
                            if slot.flag("is_default") { Pill(text: L("出厂默认"), color: .green) }
                            if slot.flag("default_disabled") { Pill(text: L("默认已停用"), color: .secondary) }
                        }
                        InfoRow(label: L("当前模型"), value: modelName(modelID) ?? (modelID ?? L("（空）")), systemImage: "cube")
                        if let err = slot.text("error"), !err.isEmpty { InlineMessage(text: err) }
                        HStack(spacing: 8) {
                            ActionButton(title: L("恢复内置模型"), systemImage: "arrow.uturn.backward",
                                         tint: .orange, busy: busyKey == "restore-\(slot.text("slot") ?? "")",
                                         disabled: busyKey != nil || !cap.flag("select") || defaultID == nil || slot.flag("is_default")) {
                                op("restore-\(slot.text("slot") ?? "")", ["op": "restore", "slot": .string(slot.text("slot") ?? "")],
                                   success: L("已恢复该槽位默认模型"))
                            }
                        }
                    }
                    Divider()
                }
            }
        }
    }

    // MARK: - 单动作（装上 / 卸下）

    private var actionsCard: some View {
        StudioCard(L("可装上 / 卸下的单动作"), systemImage: "puzzlepiece.extension.fill") {
            let actions = view?.list("actions").compactMap(\.objectValue) ?? []
            let manual = view?.list("manual_actions").compactMap(\.objectValue) ?? []
            let all = actions + manual
            if all.isEmpty {
                Text(L("暂无动作条目")).foregroundStyle(.secondary)
            }
            ForEach(Array(all.enumerated()), id: \.offset) { _, action in
                let id = action.text("id") ?? action.text("skill") ?? ""
                let name = action.text("name") ?? id
                let loaded = action.flag("loaded") || action.text("state") == "loaded"
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.subheadline.weight(.medium))
                        if let reason = action.text("reason"), !reason.isEmpty {
                            Text(reason).font(.footnote).foregroundStyle(.orange)
                        }
                    }
                    Spacer(minLength: 4)
                    Pill(text: loaded ? L("已加载/装上") : L("未装上"), color: loaded ? .green : .orange)
                }
                if let id = action.text("id"), !id.isEmpty {
                    HStack(spacing: 8) {
                        ActionButton(title: L("装上并加载"), systemImage: "arrow.down.circle.fill", tint: .green,
                                     busy: busyKey == "install-\(id)", disabled: busyKey != nil || !cap.flag("select")) {
                            op("install-\(id)", ["op": "action_install", "id": .string(id)], success: L("动作已装上并加载"), timeout: 90)
                        }
                        ActionButton(title: L("卸下"), systemImage: "arrow.up.circle.fill", tint: .orange,
                                     busy: busyKey == "uninstall-\(id)", disabled: busyKey != nil || !cap.flag("select")) {
                            op("uninstall-\(id)", ["op": "action_uninstall", "id": .string(id)], success: L("动作已卸下"), timeout: 60)
                        }
                    }
                }
                Divider()
            }
        }
    }

    // MARK: - 按键绑定

    private var bindingsCard: some View {
        StudioCard(L("动作按键绑定"), systemImage: "gamecontroller.fill") {
            let bindings = view?.list("bindings").compactMap(\.objectValue) ?? []
            if bindings.isEmpty {
                Text(L("暂无绑定")).foregroundStyle(.secondary)
            }
            ForEach(Array(bindings.enumerated()), id: \.offset) { _, b in
                let button = b.text("button") ?? ""
                let slot = b.text("slot")
                let skill = b.text("skill")
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(b.text("label") ?? button).font(.subheadline.weight(.semibold))
                        Text(button).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        Spacer()
                        if b.flag("overridden") { Pill(text: L("已改绑"), color: .orange) }
                    }
                    Text(L("当前：%@", String(describing: bindingLabel(b, slot: slot, skill: skill))))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    if let err = b.text("error"), !err.isEmpty { InlineMessage(text: err) }
                    HStack(spacing: 8) {
                        ActionButton(title: L("取消绑定 / 恢复出厂键"), systemImage: "xmark.circle", tint: .orange,
                                     busy: busyKey == "unbind-\(button)", disabled: busyKey != nil || !cap.flag("select") || button.isEmpty) {
                            op("unbind-\(button)", ["op": "unbind", "button": .string(button)], success: L("已取消绑定"))
                        }
                        if let slot, !slot.isEmpty {
                            ActionButton(title: L("绑定槽位模型"), systemImage: "link", tint: .blue,
                                         busy: busyKey == "bindslot-\(button)", disabled: busyKey != nil || !cap.flag("select")) {
                                op("bindslot-\(button)", ["op": "bind", "button": .string(button), "slot": .string(slot)],
                                   success: L("按键已绑定到 %@", String(describing: slot)))
                            }
                        }
                    }
                }
                Divider()
            }
            ActionButton(title: L("全部恢复出厂绑定"), systemImage: "arrow.counterclockwise", tint: .red,
                         busy: busyKey == "reset_bindings", disabled: busyKey != nil || !cap.flag("select")) {
                op("reset_bindings", ["op": "reset_bindings"], success: L("绑定已恢复出厂"))
            }
        }
    }

    // MARK: - 模型文件

    private var itemsCard: some View {
        StudioCard(L("模型文件"), systemImage: "shippingbox.fill") {
            let items = view?.list("items").compactMap(\.objectValue) ?? []
            if items.isEmpty {
                Text(L("暂无模型文件")).foregroundStyle(.secondary)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                itemRow(item)
                Divider()
            }
        }
    }

    @ViewBuilder
    private func itemRow(_ item: [String: JSONValue]) -> some View {
        let id = item.text("id") ?? ""
        let name = item.text("name") ?? id
        let source = item.text("source") ?? ""
        let allowed = item.list("allowed_slots").compactMap(\.stringValue)
        let canDelete = item.flag("can_delete")
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(name).font(.subheadline.weight(.semibold))
                Spacer()
                Pill(text: source == "builtin" ? L("内置") : L("导入"), color: source == "builtin" ? .blue : .purple)
                if item.flag("running") { Pill(text: L("运行中"), color: .green) }
                if !item.flag("installed") { Pill(text: L("文件不可用"), color: .red) }
            }
            if let reason = item.text("reason"), !reason.isEmpty, !canDelete || !item.flag("installed") {
                Text(reason).font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if renameID == id {
                HStack(spacing: 8) {
                    TextField(L("新名称（最多 80 字）"), text: $renameText)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                    Button(L("保存")) {
                        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        op("rename-\(id)", ["op": "rename", "id": .string(id), "name": .string(trimmed)], success: L("名称已保存"))
                        renameID = nil
                    }
                    .buttonStyle(SoftActionButtonStyle(tint: .blue))
                    .disabled(busyKey != nil || !cap.flag("rename") || renameText.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button(L("取消")) { renameID = nil }
                        .buttonStyle(SoftActionButtonStyle(tint: .secondary))
                }
            } else {
                HStack(spacing: 8) {
                    if !allowed.isEmpty && item.flag("installed") {
                        Menu {
                            ForEach(allowed, id: \.self) { slot in
                                Button(L("用作 %@", String(describing: slot))) {
                                    op("select-\(id)-\(slot)", ["op": "select", "id": .string(id), "slot": .string(slot)],
                                       success: L("已选用「%@」（不会自动开始动作）", String(describing: name)))
                                }
                            }
                        } label: {
                            Label(L("使用此模型"), systemImage: "checkmark.circle")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12).frame(minHeight: 40)
                                .foregroundStyle(.blue)
                                .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .disabled(busyKey != nil || !cap.flag("select"))
                    }
                    if source != "builtin" {
                        ActionButton(title: L("改名"), systemImage: "pencil", tint: .indigo,
                                     disabled: busyKey != nil || !cap.flag("rename")) {
                            renameText = name
                            renameID = id
                        }
                        ConfirmDeleteButton(title: L("删除"), message: L("删除「%@」？删除后如需再次使用，需要重新导入模型包。", String(describing: name))) {
                            op("delete-\(id)", ["op": "delete", "id": .string(id)], success: L("模型已删除"))
                        }
                        .disabled(busyKey != nil || !cap.flag("delete") || !canDelete)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - 导入

    private var importCard: some View {
        StudioCard(L("导入模型"), systemImage: "square.and.arrow.down.fill") {
            Picker(L("导入类型"), selection: $importKind) {
                Text(L("模型部署包（.zip / .tar.gz / .tgz）")).tag("package")
                Text(L("更多动作（.onnx / 动作包）")).tag("action")
            }
            .pickerStyle(.segmented)
            .disabled(importing)
            LabeledTextField(label: L("显示名称（可选，最多 80 字）"), text: $importName, placeholder: L("留空使用包内名称"))
                .disabled(importing)
            ActionButton(title: importing ? L("正在上传并检查…") : L("选择文件并导入"), systemImage: "doc.badge.plus",
                         tint: .blue, prominent: true, busy: importing,
                         disabled: importing || !cap.flag("import") || !client.connection.isOpen) {
                showImporter = true
            }
            if cap["import"]?.boolValue == false, let why = cap.text("import_reason"), !why.isEmpty {
                Text(L("暂时不能导入：%@", String(describing: why))).font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            messageOK = false
            message = L("选择文件失败：%@", String(describing: error.localizedDescription))
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let filename = url.lastPathComponent
            guard let data = try? Data(contentsOf: url), !data.isEmpty else {
                messageOK = false
                message = L("读不到文件内容：%@", String(describing: filename))
                return
            }
            let lowered = filename.lowercased()
            var items: [URLQueryItem] = [URLQueryItem(name: "filename", value: filename)]
            let trimmedName = importName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedName.isEmpty { items.append(URLQueryItem(name: "name", value: trimmedName)) }
            let kind = importKind
            if kind == "action" {
                let okExt = lowered.hasSuffix(".onnx") || lowered.hasSuffix(".zip") || lowered.hasSuffix(".tar.gz") || lowered.hasSuffix(".tgz")
                guard okExt else {
                    messageOK = false
                    message = L("请选择 .onnx 模型，或 ZIP、tar.gz 动作包")
                    return
                }
                items.append(URLQueryItem(name: "kind", value: "action"))
            } else {
                guard lowered.hasSuffix(".zip") || lowered.hasSuffix(".tar.gz") || lowered.hasSuffix(".tgz") else {
                    messageOK = false
                    message = L("请选择 ZIP、tar.gz 或 tgz 模型部署包")
                    return
                }
            }
            importing = true
            message = nil
            Task {
                let resp = await client.upload(path: "/api/models/import", queryItems: items, data: data, timeout: 300)
                importing = false
                if resp.ok {
                    if let data = resp.json["data"]?.objectValue { view = data }
                    messageOK = true
                    message = L("已导入「%@」", String(describing: filename))
                    client.notify(L("模型导入完成"))
                } else {
                    messageOK = false
                    message = L("导入失败：%@", String(describing: resp.error ?? L("后端没有给出原因")))
                    client.notify(L("模型导入未完成"))
                }
            }
        }
    }

    // MARK: - 操作

    private func load() async {
        guard !loading else { return }
        loading = true
        loadError = nil
        let resp = await client.get("/api/models", timeout: 15)
        loading = false
        if resp.ok, let data = resp.json["data"]?.objectValue {
            view = data
        } else if view == nil {
            loadError = resp.error ?? L("读不到模型库")
        }
    }

    private func op(_ key: String, _ args: [String: JSONValue], success: String, timeout: TimeInterval = 45) {
        guard busyKey == nil else { return }
        busyKey = key
        message = nil
        Task {
            let resp = await client.post("/api/models/op", body: .object(args), timeout: timeout)
            busyKey = nil
            if resp.ok {
                if let data = resp.json["data"]?.objectValue { view = data }
                messageOK = true
                message = success
                client.notify(success)
            } else {
                messageOK = false
                message = resp.error ?? L("操作没成")
                client.notify(L("没成：%@", String(describing: message ?? "")))
            }
        }
    }

    private func sendRawOp(_ json: JSONValue) async -> CommandResult {
        let resp = await client.post("/api/models/op", body: json, timeout: 90)
        if resp.ok {
            if let data = resp.json["data"]?.objectValue {
                await MainActor.run { view = data }
            }
            return CommandResult(ok: true, reason: L("已发送"), error: nil, data: resp.data, raw: resp.json)
        }
        return CommandResult(ok: false, reason: resp.error, error: resp.error, data: nil, raw: resp.json)
    }

    private func modelName(_ id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        let items = view?.list("items").compactMap(\.objectValue) ?? []
        return items.first(where: { $0.text("id") == id })?.text("name") ?? id
    }

    private func bindingLabel(_ b: [String: JSONValue], slot: String?, skill: String?) -> String {
        if let skill, !skill.isEmpty {
            let name = b.text("action_name")
            return (name ?? skill) + L("（技能 %@）", String(describing: skill))
        }
        if let slot, !slot.isEmpty {
            return L("槽位 %@", String(describing: slot)) + (modelName(b.text("model_id")).map { " · \($0)" } ?? "")
        }
        return b.text("default_skill") ?? L("出厂默认")
    }
}
