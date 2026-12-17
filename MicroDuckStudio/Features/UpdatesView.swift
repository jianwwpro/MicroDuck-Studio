import SwiftUI
import UniformTypeIdentifiers

/// 软件更新页：/api/updates GET/POST（check/check_auto/download/online/install/validate/rollback + 主程序 native_*），
/// 离线包上传（POST /api/updates/upload，原始字节）。
struct UpdatesView: View {
    @EnvironmentObject var client: StudioClient
    @State private var data: [String: JSONValue]?
    @State private var loading = false
    @State private var readError: String?
    @State private var submitting = false
    @State private var opError: String?
    @State private var note: String?
    @State private var confirmed = false
    @State private var showUploader = false
    @State private var uploading = false
    @State private var pending: PendingAction?

    private struct PendingAction: Identifiable {
        let op: String
        let version: String?
        let title: String
        let message: String
        let button: String
        var id: String { "\(op)-\(version ?? "")" }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .warn, text: L("更新会重启服务与主程序，请先扶稳鸭子并卸力"))
                statusCard
                softwareCard
                nativeCard
                uploadCard
                RawJSONDisclosure(title: L("更新状态完整 JSON"), value: data.map { .object($0) })
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .task {
            await refresh()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { break }
                await refresh()
            }
        }
        .confirmationDialog(pending?.title ?? "", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible) {
            if let p = pending {
                Button(p.button, role: .destructive) {
                    let action = p
                    pending = nil
                    Task { await operate(action.op, version: action.version) }
                }
                Button(L("取消"), role: .cancel) { pending = nil }
            }
        } message: {
            Text(pending?.message ?? "")
        }
        .fileImporter(isPresented: $showUploader, allowedContentTypes: [.item]) { result in
            handleUpload(result)
        }
    }

    // MARK: - 状态

    private var statusCard: some View {
        StudioCard(L("更新状态"), systemImage: "arrow.triangle.2.circlepath.circle.fill", trailing: AnyView(
            Pill(text: data == nil ? L("读取中") : (data?.flag("busy") == true ? L("任务进行中") : (data?.flag("available") == true ? L("服务可用") : L("不可用"))),
                 color: data?.flag("busy") == true ? .orange : (data?.flag("available") == true ? .green : .secondary))
        )) {
            if loading && data == nil { CenteredProgress(text: L("正在读取更新状态…")) }
            if let readError { InlineMessage(text: readError) }
            if let opError { InlineMessage(text: opError) }
            if let note { Banner(kind: .ok, text: note) }
            if let d = data {
                InfoRow(label: L("当前已安装（网页 / 语音）"), value: d.text("installed") ?? "—", systemImage: "shippingbox", monospaced: true)
                InfoRow(label: L("发布源状态"), value: sourceStateText(d.text("source_state")), systemImage: "antenna.radiowaves.left.and.right")
                InfoRow(label: L("在线更新通道"), value: d.flag("online_update") ? L("已开启") : L("未开启"), systemImage: "network")
                if let offer = updateOffer(d) {
                    InfoRow(label: L("发现新版本"), value: offer.text("version") ?? "—", systemImage: "sparkles")
                    if let notes = offer.text("notes") ?? offer.text("changelog"), !notes.isEmpty {
                        Text(notes).font(.caption).foregroundStyle(.secondary).lineLimit(6)
                    }
                }
                InfoRow(label: L("已验证可安装"), value: d.flag("ready") ? L("是") : L("否"), systemImage: "checkmark.seal")
                if let job = d["job"]?.objectValue, !job.isEmpty {
                    Divider()
                    jobView(job)
                }
                if let err = d.text("error"), !err.isEmpty { InlineMessage(text: err, isError: false) }
            }
            HStack(spacing: 8) {
                ActionButton(title: L("检查更新"), systemImage: "magnifyingglass", tint: .blue,
                             busy: submitting || data?.flag("busy") == true, disabled: submitting || data?.flag("busy") == true) {
                    Task { await operate("check", version: nil) }
                }
                ActionButton(title: L("刷新状态"), systemImage: "arrow.clockwise", tint: .teal,
                             busy: loading, disabled: loading) {
                    Task { await refresh() }
                }
            }
        }
    }

    private func jobView(_ job: [String: JSONValue]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if data?.flag("busy") == true { ProgressView().controlSize(.small) }
                Text(L("任务：%@", String(describing: job.text("operation") ?? job.text("phase") ?? "—"))).font(.subheadline.weight(.semibold))
                Spacer()
                Text(phaseText(job.text("phase"))).font(.footnote)
            }
            if let percent = job.num("percent") {
                ProgressView(value: min(max(percent, 0), 100), total: 100)
                Text("\(Format.fixed(percent, 0, unit: "%"))").font(.footnote)
            }
            if let err = job.text("error"), !err.isEmpty { InlineMessage(text: err) }
            if let reason = job.text("reason"), !reason.isEmpty {
                Text(reason).font(.footnote)
            }
            if let result = job["result"]?.objectValue, !result.isEmpty {
                JSONFieldsView(object: result, title: L("任务结果"))
            }
            if job.text("phase") != nil {
                RawJSONDisclosure(title: L("job 原始数据"), value: .object(job))
            }
        }
    }

    // MARK: - 网页 / 语音更新

    private var softwareCard: some View {
        let d = data
        let busy = submitting || d?.flag("busy") == true || d?.dict("native").flag("active") == true || d?.dict("native").flag("submitting") == true
        let candidate = d?["candidate"]?.objectValue
        let nativePhase = d?.dict("native").text("phase")
        let rollbackBlocked = d?.dict("native").flag("restorable") == true && nativePhase != "restored"
        return StudioCard(L("网页 / 语音软件"), systemImage: "shippingbox.fill") {
            if let d {
                InfoRow(label: L("已下载候选"), value: candidate?.text("version") ?? (d.flag("downloaded") ? L("已下载") : L("无")), systemImage: "arrow.down.circle")
                InfoRow(label: L("已暂存（staged）"), value: d.flag("staged") ? L("是") : L("否"), systemImage: "tray.and.arrow.down")
                if let offer = updateOffer(d) {
                    InfoRow(label: L("发布版本（catalog）"), value: offer.text("version") ?? "—", systemImage: "tag")
                }
                if let catalog = d["catalog"]?.objectValue, !catalog.isEmpty {
                    RawJSONDisclosure(title: L("catalog 目录"), value: .object(catalog))
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ActionButton(title: L("下载更新"), systemImage: "arrow.down.circle.fill", tint: .blue,
                             busy: submitting, disabled: busy || data == nil || !(data?.flag("available") == true) || data?.text("source_state") != "available" || data?["candidate"]?.objectValue == nil) {
                    Task { await operate("download", version: nil) }
                }
                ActionButton(title: L("立即在线更新"), systemImage: "sparkles", tint: .purple, prominent: true,
                             busy: submitting, disabled: busy || data == nil || !(data?.flag("online_update") == true) || updateOffer(data ?? [:]) == nil) {
                    guard let offer = updateOffer(data ?? [:]), let version = offer.text("version") else { return }
                    pending = PendingAction(op: "online", version: version,
                                            title: L("在线更新到 %@？", String(describing: version)),
                                            message: L("会下载并安装该版本网页 / 语音软件，鸭子服务会重启；请先扶稳鸭子并确认已卸力。"),
                                            button: L("下载并安装"))
                }
                ActionButton(title: L("重新验证"), systemImage: "checkmark.shield", tint: .teal,
                             busy: submitting, disabled: busy || data == nil || !(data?.flag("staged") == true)) {
                    Task { await operate("validate", version: nil) }
                }
                ActionButton(title: L("安装已验证的软件包"), systemImage: "square.and.arrow.down.on.square", tint: .green, prominent: true,
                             busy: submitting, disabled: busy || data == nil || !(data?.flag("ready") == true)) {
                    pending = PendingAction(op: "install", version: nil,
                                            title: L("安装已验证的更新？"),
                                            message: L("安装期间网页 / 语音服务会重启，页面会短暂断开。请扶稳鸭子，不要断电。"),
                                            button: L("确认安装"))
                }
                ActionButton(title: L("退回上一版网页 / 语音"), systemImage: "arrow.uturn.backward", tint: .orange,
                             busy: submitting, disabled: busy || data == nil || !(data?.flag("can_rollback") == true) || rollbackBlocked) {
                    pending = PendingAction(op: "rollback", version: nil,
                                            title: L("退回上一版网页 / 语音软件？"),
                                            message: L("会切回上一版已安装的网页 / 语音软件并重启相关服务。若刚更新过主程序配套驱动，可能需要先恢复旧驱动。"),
                                            button: L("确认退回"))
                }
            }
        }
    }

    // MARK: - 主程序更新

    private var nativeCard: some View {
        let native = data?.dict("native") ?? [:]
        let nativePhase = native.text("phase")
        let restoreEligible = native.flag("current") || nativePhase == "completed"
        let idle = !submitting && data?.flag("busy") != true && !native.flag("submitting") && native.flag("service_available") && confirmed
        return StudioCard(L("主程序（配套驱动）更新"), systemImage: "cpu.fill", trailing: AnyView(
            Pill(text: native.isEmpty ? L("无数据") : (native.flag("active") ? L("进行中") : (native.flag("supported") ? L("可管理") : L("未核验"))),
                 color: native.flag("active") ? .orange : (native.flag("supported") ? .green : .secondary))
        )) {
            if !native.isEmpty {
                if let phase = native.text("phase") { InfoRow(label: L("阶段"), value: phase, systemImage: "gearshape.2") }
                if let mode = native.text("mode") { InfoRow(label: L("模式"), value: mode == "motion" ? L("控制模式") : (mode == "commissioning" ? L("标定模式") : mode), systemImage: "figure.stand") }
                InfoRow(label: L("小助手服务"), value: native.flag("service_available") ? L("可用") : L("不可用"), systemImage: "wrench.and.screwdriver")
                InfoRow(label: L("当前主程序已核验"), value: native.flag("current") ? L("是") : L("否"), systemImage: "checkmark.seal")
                InfoRow(label: L("保护进行中"), value: native.flag("active") ? L("是") : L("否"), systemImage: "shield.lefthalf.filled")
                if let reason = native.text("reason"), !reason.isEmpty {
                    Banner(kind: .warn, text: reason)
                }
                if let err = native.text("request_error"), !err.isEmpty {
                    InlineMessage(text: err)
                }
                RawJSONDisclosure(title: L("native 原始数据"), value: .object(native))
            }
            Toggle(L("我已扶稳鸭子并确认已卸力，允许主程序更新操作"), isOn: $confirmed)
                .font(.caption)
            HStack(spacing: 8) {
                ActionButton(title: L("安装主程序更新"), systemImage: "arrow.down.circle.fill", tint: .green, prominent: true,
                             busy: submitting, disabled: !idle || !native.flag("available") || !native.flag("supported") || native.flag("current") || native.flag("active") || (native.flag("restorable") && !native.flag("direct_upgrade"))) {
                    pending = PendingAction(op: "native_install", version: nil,
                                            title: L("安装主程序更新？"),
                                            message: L("会替换主程序并重启控制服务，期间鸭子会卸力；请扶稳鸭子、不要断电。"),
                                            button: L("确认安装主程序"))
                }
                ActionButton(title: L("恢复主程序（安装失败时）"), systemImage: "arrow.uturn.backward.circle.fill", tint: .red,
                             busy: submitting, disabled: !idle || !native.flag("active")) {
                    pending = PendingAction(op: "native_recover", version: nil,
                                            title: L("恢复旧主程序？"),
                                            message: L("仅在主程序更新失败或保护仍激活时使用；会恢复并核验旧主程序，请扶稳鸭子。"),
                                            button: L("确认恢复"))
                }
                ActionButton(title: L("恢复旧配套驱动"), systemImage: "arrow.clockwise.circle.fill", tint: .orange,
                             busy: submitting, disabled: !idle || !native.flag("supported") || native.text("bundle_schema") != "microduck-controller-payload/1" || !native.flag("restorable") || !restoreEligible || native.flag("active")) {
                    pending = PendingAction(op: "native_restore", version: nil,
                                            title: L("恢复旧配套驱动？"),
                                            message: L("会恢复备份的旧配套驱动并重启，之后才能退回旧网页 / 语音。请扶稳鸭子。"),
                                            button: L("确认恢复旧驱动"))
                }
            }
        }
    }

    // MARK: - 离线包

    private var uploadCard: some View {
        StudioCard(L("上传离线更新包"), systemImage: "doc.badge.plus") {
            ActionButton(title: uploading ? L("正在上传…") : L("选择离线包（.tar，最大 160 MiB）"), systemImage: "folder",
                         tint: .indigo, busy: uploading, disabled: uploading || submitting) {
                showUploader = true
            }
        }
    }

    // MARK: - 操作

    private func refresh() async {
        guard !loading, !submitting, !uploading else { return }
        loading = true
        let resp = await client.get("/api/updates", timeout: 10)
        loading = false
        if resp.ok {
            var next = resp.json.objectValue ?? [:]
            next.removeValue(forKey: "ok")
            if next["available"] == nil, let d = data {
                for (k, v) in d where k != "native" { next[k] = v }
            }
            if next["native"] == nil, let d = data, let n = d["native"] { next["native"] = n }
            data = next
            readError = nil
        } else if data == nil {
            readError = resp.error ?? L("暂时无法读取更新状态")
        }
    }

    private func operate(_ op: String, version: String?) async {
        guard !submitting, !uploading else { return }
        submitting = true
        opError = nil
        note = nil
        var body: [String: JSONValue] = ["op": .string(op)]
        if op == "online" {
            guard let version else { submitting = false; return }
            body["version"] = .string(version)
        }
        let resp = await client.post("/api/updates", body: .object(body), timeout: 25)
        submitting = false
        if resp.ok {
            let obj = resp.json.objectValue ?? [:]
            var merged = data ?? [:]
            for (k, v) in obj where k != "ok" { merged[k] = v }
            if let d = data, obj["native"] == nil, let n = d["native"] { merged["native"] = n }
            data = merged
            if let err = resp.json["error"]?.stringValue, !err.isEmpty {
                opError = nil
                note = err
            } else {
                note = L("已提交：%@", String(describing: op))
                if op.hasPrefix("native_") { confirmed = false }
            }
            await refresh()
        } else {
            opError = resp.error ?? L("更新操作未完成")
        }
    }

    private func handleUpload(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            opError = L("选择文件失败：%@", String(describing: error.localizedDescription))
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent
            guard name.lowercased().hasSuffix(".tar") else {
                opError = L("离线更新包只接受 .tar 文件")
                return
            }
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize, size > 0, size <= 160 * 1024 * 1024 else {
                opError = L("请选择 160 MiB 以内的软件更新包")
                return
            }
            guard let bytes = try? Data(contentsOf: url), !bytes.isEmpty else {
                opError = L("读不到离线包内容")
                return
            }
            uploading = true
            opError = nil
            note = nil
            Task {
                let resp = await client.upload(path: "/api/updates/upload", queryItems: [], data: bytes, timeout: 300)
                uploading = false
                if resp.ok {
                    let obj = resp.json.objectValue ?? [:]
                    var merged = data ?? [:]
                    for (k, v) in obj where k != "ok" { merged[k] = v }
                    if let d = data, obj["native"] == nil, let n = d["native"] { merged["native"] = n }
                    data = merged
                    note = L("离线包「%@」已上传，请查看状态并按提示重新验证 / 安装", String(describing: name))
                } else {
                    opError = resp.error ?? L("离线包上传失败")
                }
            }
        }
    }

    // MARK: - 工具

    private func updateOffer(_ d: [String: JSONValue]) -> [String: JSONValue]? {
        guard d.text("source_state") == "available",
              let candidate = d["candidate"]?.objectValue,
              let version = candidate.text("version"), version != d.text("installed") else { return nil }
        return candidate
    }

    private func sourceStateText(_ s: String?) -> String {
        switch s {
        case "available": return L("有可用更新")
        case "up_to_date": return L("已是最新")
        case "no_release": return L("尚无发布版本")
        case "network_error": return L("网络检查失败")
        case "installed_unknown": return L("无法核对当前版本")
        default: return s ?? "—"
        }
    }

    private func phaseText(_ phase: String?) -> String {
        switch phase {
        case "queued": return L("等待任务启动")
        case "uploading": return L("上传中")
        case "checking": return L("检查发布源")
        case "downloading": return L("下载中")
        case "downloaded": return L("已下载")
        case "preflight": return L("检查接管状态")
        case "verifying": return L("验证签名与软件包")
        case "extracting": return L("验证运行文件")
        case "swapping": return L("切换版本")
        case "applying": return L("启动服务")
        case "health_gate": return L("检查服务健康")
        case "committing": return L("记录安装结果")
        case "rolling_back": return L("正在恢复上一版")
        case "recovering": return L("核对升级结果")
        case "completed": return L("任务完成")
        case "failed": return L("任务失败")
        case "interrupted": return L("任务曾中断")
        case "waiting_validation": return L("等待重新验证")
        case "rolled_back": return L("更新失败，已恢复旧版")
        case nil: return "—"
        default: return phase ?? "—"
        }
    }
}
