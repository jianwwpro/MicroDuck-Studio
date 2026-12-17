import SwiftUI
import UniformTypeIdentifiers

/// 服务器与安全：服务器地址、网页登录密码、退出登录、官方维护能力（备份 / 恢复 / 安全关机）。
struct ServerSettingsView: View {
    @EnvironmentObject var client: StudioClient
    @State private var serverText = ""
    @State private var serverBusy = false
    @State private var serverMessage: String?
    @State private var serverMessageOK = true

    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var passwordBusy = false
    @State private var passwordMessage: String?
    @State private var passwordMessageOK = true
    @State private var showClearPasswordConfirm = false
    @State private var showLogoutConfirm = false

    @State private var maintBusy = false
    @State private var maintError: String?
    @State private var maintNote: String?
    @State private var backupFile: BackupFile?
    @State private var showRestorePicker = false
    @State private var archiveBase64 = ""
    @State private var preview: [String: JSONValue]?
    @State private var restorePassword = ""
    @State private var restoreRequestID = ""
    @State private var restoring = false
    @State private var showShutdownConfirm = false
    @State private var showRestoreConfirm = false
    @State private var syncedServer = false

    private struct BackupFile: Identifiable {
        let id = UUID()
        let url: URL
        let name: String
        let bytes: Int
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                serverCard
                LanScanPanel { studio in
                    serverText = studio.address
                    serverMessageOK = true
                    serverMessage = "已发现 \(studio.endpoint)，点「保存并重连」使用"
                }
                passwordCard
                maintenanceCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            if !syncedServer {
                serverText = client.serverURLString
                syncedServer = true
            }
            if let id = restoreRequestID.isEmpty ? nil : restoreRequestID {
                Task { await recoverRestore(id) }
            }
        }
        .onChange(of: client.serverURLString) { _, newValue in
            if !syncedServer { serverText = newValue }
        }
        .confirmationDialog("清除网页登录密码？", isPresented: $showClearPasswordConfirm, titleVisibility: .visible) {
            Button("清除密码", role: .destructive) { Task { await clearPassword() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清除后所有设备都需要重新进入无密码模式；SSH、AI 与软件更新等能力会因缺少网页密码而不可用，直到重新设置。")
        }
        .confirmationDialog("退出登录？", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                Task { await client.logout() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只退出当前手机的网页会话，不会停止鸭子，也不会修改任何设置。")
        }
        .confirmationDialog("确认恢复备份配置？", isPresented: $showRestoreConfirm, titleVisibility: .visible) {
            Button("恢复并重启相关服务", role: .destructive) { Task { await runRestore() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("系统会先备份当前配置，再恢复所列配置并重启相关服务；恢复期间连接会断开。请先扶稳鸭子并卸力。")
        }
        .confirmationDialog("确定安全关机？", isPresented: $showShutdownConfirm, titleVisibility: .visible) {
            Button("安全关机", role: .destructive) { Task { await shutdown() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("请先将鸭子放稳或扶住，关机会卸力。收到确认后请等待至少 20 秒、确认设备停止运行后再断电。")
        }
        .fileImporter(isPresented: $showRestorePicker, allowedContentTypes: [.item]) { result in
            handleRestorePick(result)
        }
    }

    // MARK: - 服务器地址

    private var serverCard: some View {
        StudioCard("服务器地址", systemImage: "network") {
            if let serverMessage { Banner(kind: serverMessageOK ? .ok : .error, text: serverMessage) }
            LabeledTextField(label: "Studio 地址", text: $serverText, placeholder: "http://10.42.0.1:8000", keyboard: .URL)
                .disabled(serverBusy || serverBusy)
            HStack(spacing: 8) {
                ActionButton(title: "保存地址", systemImage: "square.and.arrow.down", tint: .blue,
                             busy: serverBusy, disabled: serverBusy) {
                    saveServer(connect: false)
                }
                ActionButton(title: "保存并重连", systemImage: "arrow.clockwise", tint: .green, prominent: true,
                             busy: serverBusy, disabled: serverBusy) {
                    saveServer(connect: true)
                }
            }
            ActionButton(title: "退出当前登录", systemImage: "rectangle.portrait.and.arrow.right", tint: .red,
                         disabled: serverBusy || client.session == nil) {
                showLogoutConfirm = true
            }
        }
    }

    private func saveServer(connect: Bool) {
        guard !serverBusy else { return }
        guard StudioClient.normalizeServer(serverText) != nil else {
            serverMessageOK = false
            serverMessage = "地址格式不对，例如 http://10.42.0.1:8000"
            return
        }
        serverMessage = nil
        serverBusy = true
        client.serverURLString = serverText
        client.saveServer()
        serverText = client.serverURLString
        if connect {
            Task {
                await client.connectToServer()
                serverBusy = false
                serverMessageOK = client.connection.isOpen
                serverMessage = client.connection.isOpen ? "已保存并重连 Studio" : (client.connection == .auth ? "已连接但需要登录" : (client.lastError ?? "重连失败"))
            }
        } else {
            serverBusy = false
            serverMessageOK = true
            serverMessage = "服务器地址已保存（下次连接或重连时生效）"
        }
    }

    // MARK: - 网页密码

    private var passwordCard: some View {
        StudioCard("网页登录密码", systemImage: "lock.shield.fill", trailing: AnyView(
            Pill(text: client.hasPassword ? "已设置" : "未设置", color: client.hasPassword ? .green : .orange)
        )) {
            if let passwordMessage { Banner(kind: passwordMessageOK ? .ok : .error, text: passwordMessage) }
            LabeledTextField(label: client.hasPassword ? "新密码（至少 6 位）" : "网页登录密码（至少 6 位）",
                             text: $newPassword, placeholder: "至少 6 位", secure: true)
            LabeledTextField(label: "再输入一次", text: $confirmPassword, placeholder: "确认密码", secure: true)
            if !newPassword.isEmpty || !confirmPassword.isEmpty, !passwordFormValid {
                Text(passwordFormHint).font(.footnote).foregroundStyle(.orange)
            }
            HStack(spacing: 8) {
                ActionButton(title: client.hasPassword ? "修改密码" : "设置密码",
                             systemImage: "checkmark.shield.fill", tint: .green, prominent: true,
                             busy: passwordBusy, disabled: passwordBusy || !passwordFormValid) {
                    Task { await setPassword() }
                }
                if client.hasPassword {
                    ActionButton(title: "清除密码", systemImage: "lock.open", tint: .red,
                                 disabled: passwordBusy) {
                        showClearPasswordConfirm = true
                    }
                }
            }
        }
    }

    private var passwordFormValid: Bool {
        newPassword.count >= 6 && newPassword == confirmPassword
    }

    private var passwordFormHint: String {
        if newPassword.count < 6 { return "密码至少 6 位。" }
        if newPassword != confirmPassword { return "两次输入不一样。" }
        return "可以提交。"
    }

    private func setPassword() async {
        guard passwordFormValid, !passwordBusy else { return }
        passwordBusy = true
        passwordMessage = nil
        let err = await client.setPassword(action: "set", password: newPassword, confirm: confirmPassword)
        passwordBusy = false
        if let err {
            passwordMessageOK = false
            passwordMessage = err
        } else {
            passwordMessageOK = true
            passwordMessage = "网页登录密码已保存"
            newPassword = ""
            confirmPassword = ""
        }
    }

    private func clearPassword() async {
        guard !passwordBusy else { return }
        passwordBusy = true
        passwordMessage = nil
        let err = await client.setPassword(action: "clear", password: nil, confirm: nil)
        passwordBusy = false
        if let err {
            passwordMessageOK = false
            passwordMessage = err
        } else {
            passwordMessageOK = true
            passwordMessage = "网页登录密码已清除，需要重新登录"
            newPassword = ""
            confirmPassword = ""
            _ = await client.refreshSession()
        }
    }

    // MARK: - 维护

    private var maintenanceCard: some View {
        StudioCard("关机与备份", systemImage: "externaldrive.fill") {
            if let maintError { InlineMessage(text: maintError) }
            if let maintNote { Banner(kind: .info, text: maintNote) }
            if maintBusy || restoring {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(restoring ? "正在核对恢复结果，请勿断电…" : "正在处理，请勿断电…")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            HStack(spacing: 8) {
                ActionButton(title: "导出备份（ZIP）", systemImage: "square.and.arrow.down.fill", tint: .blue,
                             busy: maintBusy && archiveBase64.isEmpty && !restoring,
                             disabled: maintBusy || restoring || !client.connection.isOpen) {
                    Task { await downloadBackup() }
                }
                if let backupFile {
                    ShareLink(item: backupFile.url) {
                        Label("分享备份", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).frame(minHeight: 40)
                            .foregroundStyle(.blue)
                            .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
            Divider()
            Text("导入备份").font(.subheadline.weight(.semibold))
            ActionButton(title: "选择备份文件（.zip，≤16 MB）", systemImage: "doc.badge.plus", tint: .indigo,
                         disabled: maintBusy || restoring) {
                showRestorePicker = true
            }
            if let preview {
                let files = preview.list("files").compactMap(\.stringValue)
                VStack(alignment: .leading, spacing: 8) {
                    Text("将恢复 \(files.count) 份配置").font(.subheadline)
                    LabeledTextField(label: "恢复前请再输入网页登录密码", text: $restorePassword,
                                     placeholder: "网页登录密码", secure: true)
                    ActionButton(title: "确认恢复配置", systemImage: "arrow.clockwise.circle.fill", tint: .red,
                                 prominent: true, disabled: maintBusy || restoring || restorePassword.isEmpty) {
                        showRestoreConfirm = true
                    }
                }
                .padding(10)
                .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Divider()
            Text("安全关机").font(.subheadline.weight(.semibold))
            ActionButton(title: "鸭子安全关机", systemImage: "power", tint: .red,
                         disabled: maintBusy || restoring || !client.connection.isOpen) {
                showShutdownConfirm = true
            }
        }
    }

    // MARK: - 维护操作

    private func downloadBackup() async {
        guard !maintBusy else { return }
        maintBusy = true
        maintError = nil
        let result = await client.download("/api/maintenance", timeout: 120)
        maintBusy = false
        guard let data = result.data, !data.isEmpty else {
            maintError = "备份导出失败：\(result.error ?? "后端未返回内容")"
            return
        }
        let name = cleanName(result.filename, fallback: "microduck-backup-\(timestamp()).zip")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MicroDuckStudio-Backups", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            backupFile = BackupFile(url: url, name: name, bytes: data.count)
            maintNote = "备份已生成，请确认保存或分享文件"
        } catch {
            maintError = "无法写入临时备份文件：\(error.localizedDescription)"
        }
    }

    private func handleRestorePick(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            maintError = "选择备份文件失败：\(error.localizedDescription)"
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent
            guard name.lowercased().hasSuffix(".zip") else {
                maintError = "备份文件必须是 .zip"
                return
            }
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                  let size = values.fileSize, size > 0, size <= 16 * 1024 * 1024 else {
                maintError = "备份文件不能超过 16 MB 且不能为空"
                return
            }
            guard let data = try? Data(contentsOf: url), !data.isEmpty else {
                maintError = "读不到备份文件内容"
                return
            }
            preview = nil
            archiveBase64 = ""
            restorePassword = ""
            restoreRequestID = ""
            maintBusy = true
            maintError = nil
            maintNote = nil
            let encoded = data.base64EncodedString()
            Task {
                let resp = await client.post("/api/maintenance", body: [
                    "op": "preview", "archive": .string(encoded)
                ], timeout: 50)
                maintBusy = false
                if resp.ok {
                    archiveBase64 = encoded
                    preview = resp.json.objectValue ?? [:]
                    maintNote = "校验通过，请核对后恢复"
                } else {
                    maintError = "校验失败：\(resp.error ?? "后端拒绝")"
                }
            }
        }
    }

    private func runRestore() async {
        guard !restoring, !archiveBase64.isEmpty else { return }
        guard !restorePassword.isEmpty else {
            maintError = "请输入网页登录密码"
            return
        }
        restoring = true
        maintError = nil
        maintNote = nil
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        restoreRequestID = id
        let body: [String: JSONValue] = [
            "op": "restore", "archive": .string(archiveBase64),
            "confirmed": true, "password": .string(restorePassword), "request_id": .string(id)
        ]
        let resp = await client.post("/api/maintenance", body: .object(body), timeout: 50)
        if !resp.ok && resp.status >= 400 && resp.status < 500 {
            restoreRequestID = ""
            restoring = false
            maintError = resp.error ?? "恢复请求被拒绝"
            return
        }
        restorePassword = ""
        await recoverRestore(id)
        restoring = false
    }

    private func recoverRestore(_ id: String) async {
        let wasRestoring = restoring
        restoring = true
        defer { if !wasRestoring { restoring = false } }
        maintNote = "正在核对恢复结果…"
        for _ in 0..<60 {
            if Task.isCancelled { return }
            let resp = await client.get("/api/maintenance?restore=\(id)", timeout: 6)
            if resp.status == 401 {
                maintError = "请重新登录后查看恢复结果"
                return
            }
            if resp.ok {
                if resp.json["id"]?.stringValue == id {
                    let phase = resp.json["phase"]?.stringValue
                    if phase == "completed" {
                        restoreRequestID = ""
                        preview = nil
                        archiveBase64 = ""
                        let n = resp.json["restored"]?.intValue ?? 0
                        let backup = resp.json["backup"]?.stringValue ?? "—"
                        maintNote = "已恢复 \(n) 份配置。恢复前备份：\(backup)"
                        maintError = nil
                        return
                    }
                    if phase == "failed" {
                        restoreRequestID = ""
                        maintNote = nil
                        maintError = resp.json["error"]?.stringValue ?? "恢复失败，请查看维护日志"
                        return
                    }
                }
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        maintNote = "设备尚未确认恢复结果。重新连接后回到本页可继续核对。"
    }

    private func shutdown() async {
        guard !maintBusy else { return }
        maintBusy = true
        maintError = nil
        maintNote = nil
        let resp = await client.post("/api/maintenance", body: ["op": "shutdown", "confirmed": true], timeout: 50)
        maintBusy = false
        if resp.ok {
            maintNote = "关机已安排，页面断开属于正常现象。请等待至少 20 秒、确认设备已停止运行后再切断电源。"
        } else if resp.status == 0 {
            maintNote = "连接已中断，未收到关机回执。请确认系统已停止运行后再断电。"
        } else {
            maintError = resp.error ?? "关机未确认"
        }
    }

    // MARK: - 工具

    private func cleanName(_ suggested: String?, fallback: String) -> String {
        let raw = (suggested?.isEmpty == false ? suggested! : fallback)
        let base = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:")).last ?? raw
        return base.isEmpty ? fallback : base
    }

    private func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}
