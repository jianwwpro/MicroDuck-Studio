import SwiftUI
import UIKit

/// SSH 远程登录：官方 `POST /api/ssh`（status / on / off / add_key / remove_key）。
/// 打开密码登录与登记公钥都要求先设置网页登录密码。
struct SshView: View {
    @EnvironmentObject var client: StudioClient
    @State private var ssh: [String: JSONValue]?
    @State private var loading = false
    @State private var loadError: String?
    @State private var busy = false
    @State private var message: String?
    @State private var messageOK = true
    @State private var password = ""
    @State private var confirm = ""
    @State private var publicKey = ""
    @State private var showOffConfirm = false
    @State private var removeTarget: String?

    private var keys: [[String: JSONValue]] {
        ssh?.list("key_list").compactMap(\.objectValue) ?? []
    }
    private var passwordLoginOn: Bool { ssh?.flag("password_login") == true }
    private var sshActive: Bool? { ssh?["ssh_active"]?.boolValue }
    private var user: String { ssh?.text("user") ?? "radxa" }
    private var host: String {
        if let net = client.state?.net {
            if let ip = net.text("ip_now"), !ip.isEmpty { return ip }
            if let ip = net.text("ip4"), !ip.isEmpty { return ip }
        }
        return URL(string: client.serverURLString)?.host ?? "10.42.0.1"
    }
    private var sshCommand: String { "ssh \(user)@\(host)" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .warn, text: L("SSH 可以完全控制鸭子主板，操作前请先设置网页登录密码"))
                if !client.hasPassword {
                    Banner(kind: .warn, text: L("请先在「服务器与安全」设置网页登录密码"))
                }
                statusCard
                passwordCard
                keyCard
                connectionCard
                RawJSONDisclosure(title: L("SSH 原始状态"), value: ssh.map { .object($0) })
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog(L("关闭 SSH 密码登录？"), isPresented: $showOffConfirm, titleVisibility: .visible) {
            Button(L("关闭密码登录"), role: .destructive) {
                Task { await call(["action": "off"], success: L("SSH 密码登录已关闭，只认公钥")) }
            }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("关闭后只能使用已登记的公钥登录；已设置的系统密码不会再用于 SSH 密码登录。"))
        }
        .confirmationDialog(L("删除这把公钥？"), isPresented: Binding(
            get: { removeTarget != nil },
            set: { if !$0 { removeTarget = nil } }
        ), titleVisibility: .visible) {
            Button(L("删除公钥"), role: .destructive) {
                let fp = removeTarget
                removeTarget = nil
                guard let fp else { return }
                Task { await call(["action": "remove_key", "fp": .string(fp)], success: L("公钥已删除")) }
            }
            Button(L("取消"), role: .cancel) { removeTarget = nil }
        } message: {
            Text(L("删除后使用这把钥匙的电脑将无法再登录 SSH。"))
        }
    }

    // MARK: - 状态

    private var statusCard: some View {
        StudioCard(L("SSH 状态"), systemImage: "terminal.fill", trailing: AnyView(
            Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                .disabled(loading || busy)
        )) {
            if loading && ssh == nil { CenteredProgress(text: L("正在读取 SSH 状态…")) }
            if let loadError { InlineMessage(text: loadError) }
            if let message { Banner(kind: messageOK ? .ok : .error, text: message) }
            if let ssh {
                InfoRow(label: L("密码登录"),
                        value: ssh["password_login"] == nil ? L("读不到") : (passwordLoginOn ? L("已开启") : L("关闭（只认公钥）")),
                        systemImage: "key.fill")
                InfoRow(label: L("SSH 服务"),
                        value: sshActive == nil ? L("读不到") : (sshActive == true ? L("运行中") : L("未运行")),
                        systemImage: "network")
                InfoRow(label: L("系统用户"), value: user, systemImage: "person.fill", monospaced: true)
                InfoRow(label: L("已登记公钥"), value: L("%@ 把", String(describing: keys.count)), systemImage: "key.horizontal.fill")
                if sshActive == false {
                    Banner(kind: .warn, text: L("SSH 服务未运行，登录会失败"))
                }
            }
        }
    }

    // MARK: - 密码登录

    private var passwordCard: some View {
        StudioCard(passwordLoginOn ? L("修改 SSH 系统登录密码") : L("开启 SSH 密码登录"), systemImage: "lock.fill") {
            if !client.hasPassword {
                Text(L("请先设置网页登录密码")).foregroundStyle(.orange)
            } else {
                LabeledTextField(label: passwordLoginOn ? L("新的 SSH 系统登录密码") : L("SSH 系统登录密码"),
                                 text: $password, placeholder: L("8–64 位"), secure: true)
                LabeledTextField(label: L("再输入一次"), text: $confirm, placeholder: L("确认密码"), secure: true)
                HStack(spacing: 8) {
                    ActionButton(title: passwordLoginOn ? L("修改密码") : L("保存密码并开启 SSH"),
                                 systemImage: "checkmark.shield.fill", tint: .green, prominent: true,
                                 busy: busy, disabled: !formPwValid || ssh == nil || busy) {
                        let pw = password
                        Task {
                            let ok = await call(["action": "on", "password": .string(pw), "confirm": .string(pw)],
                                                success: passwordLoginOn ? L("SSH 登录密码已修改") : L("SSH 密码登录已开启"))
                            if ok { password = ""; confirm = "" }
                        }
                    }
                    if passwordLoginOn {
                        ActionButton(title: L("关闭密码登录"), systemImage: "lock.open", tint: .red,
                                     disabled: busy || ssh == nil) {
                            showOffConfirm = true
                        }
                    }
                }
                if !password.isEmpty || !confirm.isEmpty, !formPwValid {
                    Text(L("密码需 8–64 位，且两次输入一致")).font(.footnote).foregroundStyle(.orange)
                }
            }
        }
    }

    private var formPwValid: Bool {
        password.count >= 8 && password.count <= 64 && password == confirm && password.lowercased() != "microduck"
    }

    // MARK: - 公钥

    private var keyCard: some View {
        StudioCard(L("SSH 公钥"), systemImage: "key.horizontal.fill") {
            if !client.hasPassword {
                Text(L("请先设置网页登录密码")).foregroundStyle(.orange)
            } else {
                TextEditor(text: $publicKey)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 96)
                    .padding(6)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                ActionButton(title: L("登记这把公钥"), systemImage: "plus.circle.fill", tint: .blue, prominent: true,
                             busy: busy, disabled: publicKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy) {
                    let key = publicKey
                    Task {
                        let ok = await call(["action": "add_key", "key": .string(key)], success: L("公钥已登记"))
                        if ok { publicKey = "" }
                    }
                }
                Divider()
                if keys.isEmpty {
                    Text(L("暂无公钥")).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(keys.enumerated()), id: \.offset) { _, k in
                        let fp = k.text("fp") ?? ""
                        VStack(alignment: .leading, spacing: 4) {
                            Text(k.text("comment") ?? L("（没有注释）")).font(.subheadline.weight(.semibold))
                            Text("\(k.text("type") ?? "ssh-key") \(fp.prefix(19))…")
                                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                                .lineLimit(2).textSelection(.enabled)
                            Button(role: .destructive) {
                                if !fp.isEmpty { removeTarget = fp }
                            } label: {
                                Label(L("删除"), systemImage: "trash").font(.caption.weight(.semibold))
                            }
                            .disabled(busy || fp.isEmpty)
                        }
                        .padding(.vertical, 3)
                        Divider()
                    }
                }
            }
        }
    }

    // MARK: - 连接说明

    private var connectionCard: some View {
        StudioCard(L("连接说明"), systemImage: "network") {
            InfoRow(label: L("主板地址"), value: host, systemImage: "desktopcomputer", monospaced: true)
            InfoRow(label: L("用户名"), value: user, systemImage: "person.fill", monospaced: true)
            InfoRow(label: L("端口"), value: "22", systemImage: "number", monospaced: true)
            InfoRow(label: L("登录命令"), value: sshCommand, systemImage: "terminal", monospaced: true)
            InfoRow(label: L("认证方式"),
                    value: passwordLoginOn ? L("SSH 系统登录密码（或已登记公钥）") : (keys.isEmpty ? L("都未配置") : L("已登记公钥（密码登录关闭）")),
                    systemImage: "key")
            Button {
                UIPasteboard.general.string = sshCommand
                messageOK = true
                message = L("已复制 SSH 命令")
            } label: {
                Label(L("复制 SSH 命令"), systemImage: "doc.on.doc")
            }
            .buttonStyle(SoftActionButtonStyle(tint: .blue))
            RawJSONDisclosure(title: L("当前网络（state.net）"), value: client.state.map { .object($0.net) })
        }
    }

    // MARK: - 操作

    private func load() async {
        guard !loading, !busy else { return }
        loading = true
        loadError = nil
        defer { loading = false }
        let resp = await client.post("/api/ssh", body: ["action": "status"], timeout: 20)
        if resp.ok, let obj = resp.json["ssh"]?.objectValue {
            ssh = obj
        } else if ssh == nil {
            loadError = resp.error ?? L("读不到 SSH 状态")
        }
    }

    private func call(_ body: [String: JSONValue], success: String) async -> Bool {
        guard !busy else { return false }
        busy = true
        message = nil
        defer { busy = false }
        let resp = await client.post("/api/ssh", body: .object(body), timeout: 60)
        if resp.ok {
            if let obj = resp.json["ssh"]?.objectValue { ssh = obj }
            var text = success
            if body["action"]?.stringValue == "add_key" {
                if resp.json["added"]?.truthy == false { text = L("这把公钥本来就登记过了") }
            } else if body["action"]?.stringValue == "remove_key" {
                if resp.json["removed"]?.truthy == false { text = L("这把公钥已不存在") }
            }
            messageOK = true
            message = text
            client.notify(text)
            return true
        } else {
            messageOK = false
            message = L("操作没成：%@", String(describing: resp.error ?? L("后端拒绝")))
            client.notify(L("SSH 操作没成"))
            return false
        }
    }
}
