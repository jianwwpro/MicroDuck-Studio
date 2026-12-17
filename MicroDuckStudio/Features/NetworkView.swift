import SwiftUI

/// 配网页：扫描 WiFi、连接 / 忘记、开关鸭子热点；通过官方 WS `net.op` 与 state.net。
struct NetworkView: View {
    @EnvironmentObject var client: StudioClient
    @State private var networks: [[String: JSONValue]] = []
    @State private var cached = false
    @State private var scanAt: Double?
    @State private var scanning = false
    @State private var scanError: String?
    @State private var selectedSSID: String?
    @State private var psk = ""
    @State private var busyKey: String?
    @State private var message: String?
    @State private var messageOK = true
    @State private var confirmKind: ConfirmKind?

    private enum ConfirmKind: Identifiable {
        case connect(ssid: String)
        case hotspotUp
        case hotspotDown(ssid: String?)
        case forget(ssid: String)

        var id: String {
            switch self {
            case .connect(let ssid): return "connect-\(ssid)"
            case .hotspotUp: return "hotspot-up"
            case .hotspotDown(let ssid): return "hotspot-down-\(ssid ?? "")"
            case .forget(let ssid): return "forget-\(ssid)"
            }
        }
    }

    private var net: [String: JSONValue] { client.state?.net ?? [:] }
    private var known: Bool { net.flag("known") }
    private var hotspot: [String: JSONValue] { net.dict("hotspot") }
    private var currentSSID: String? { net.text("ssid") }
    private var hotspotSSID: String { hotspot.text("ssid") ?? "Microduck-xxxx" }
    private var hotspotPSK: String { hotspot.text("psk") ?? "microduck" }
    private var hotspotURL: String { net.text("url_hotspot") ?? "http://10.42.0.1:8000" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .warn, text: "切换网络会断开手机当前连接",
                       detail: "鸭子热点：\(hotspotSSID) / \(hotspotPSK)")
                statusCard
                scanCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await refreshNetAndScan() }
        .onAppear { Task { await refreshNetAndScan() } }
        .confirmationDialog(confirmTitle, isPresented: Binding(
            get: { confirmKind != nil },
            set: { if !$0 { confirmKind = nil } }
        ), titleVisibility: .visible) {
            Button(confirmButton, role: .destructive) {
                let action = confirmKind
                confirmKind = nil
                runConfirmed(action)
            }
            Button("取消", role: .cancel) { confirmKind = nil }
        } message: {
            Text(confirmMessage)
        }
    }

    // MARK: - 当前网络

    private var statusCard: some View {
        StudioCard("当前网络", systemImage: "wifi", trailing: AnyView(
            Pill(text: known ? modeLabel(net.text("mode")) : "未知", color: known ? (net.text("mode") == "hotspot" ? .orange : .green) : .secondary)
        )) {
            if let message { Banner(kind: messageOK ? .ok : .error, text: message) }
            if known {
                InfoRow(label: "模式", value: modeLabel(net.text("mode")), systemImage: "wifi.router")
                if let ssid = net.text("ssid") {
                    InfoRow(label: "已连接 WiFi", value: ssid, systemImage: "wifi")
                    if let signal = net.int("signal") { InfoRow(label: "信号", value: "\(signal)", systemImage: "cellularbars") }
                } else {
                    InfoRow(label: "已连接 WiFi", value: "—", systemImage: "wifi.slash")
                }
                if let ip = net.text("ip4") { InfoRow(label: "当前 IP", value: ip, systemImage: "network", monospaced: true) }
                if let ipNow = net.text("ip_now") { InfoRow(label: "当前可用地址", value: ipNow, systemImage: "link", monospaced: true) }
                if let host = net.text("hostname") { InfoRow(label: "主机名", value: host, systemImage: "desktopcomputer") }
                if let urlHost = net.text("url_host") { InfoRow(label: "Host 地址", value: urlHost, systemImage: "globe", monospaced: true) }
                if let urlLocal = net.text("url_local") { InfoRow(label: "本地地址", value: urlLocal, systemImage: "globe", monospaced: true) }
                InfoRow(label: "鸭子热点", value: "\(hotspotSSID) / 密码 \(hotspotPSK) / \(hotspot.text("ip") ?? "10.42.0.1")", systemImage: "antenna.radiowaves.left.and.right")
                if net.flag("busy") {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("正在切换网络…").font(.caption).foregroundStyle(.orange)
                    }
                }
                if let lt = net["last_try"]?.objectValue, !lt.isEmpty {
                    Divider()
                    let ok = lt["ok"]?.boolValue ?? false
                    Banner(kind: ok ? .ok : .warn, text: "上次尝试连「\(lt.text("ssid") ?? "?")」\(ok ? "成功" : "没成功")",
                           detail: [lt.text("reason_text"), lt.text("detail")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                }
            } else {
                EmptyHint(text: "还没连上 Studio", systemImage: "wifi.slash")
            }
        }
    }

    // MARK: - 扫描

    private var scanCard: some View {
        StudioCard("附近的 WiFi", systemImage: "wifi.circle.fill", trailing: AnyView(
            Button { Task { await scan() } } label: {
                if scanning { ProgressView().controlSize(.small) }
                else { Image(systemName: "arrow.clockwise") }
            }
            .disabled(scanning || busyKey != nil)
        )) {
            HStack(spacing: 8) {
                ActionButton(title: scanning ? "正在扫描…" : "扫描附近 WiFi", systemImage: "wifi",
                             tint: .blue, prominent: true, busy: scanning, disabled: scanning || busyKey != nil) {
                    Task { await scan() }
                }
                if known, net.text("mode") == "hotspot" {
                    ActionButton(title: "重新开启鸭子热点", systemImage: "antenna.radiowaves.left.and.right",
                                 tint: .orange, busy: busyKey == "hotspot-up", disabled: busyKey != nil) {
                        confirmKind = .hotspotUp
                    }
                } else if known {
                    ActionButton(title: "切回鸭子热点", systemImage: "antenna.radiowaves.left.and.right",
                                 tint: .orange, busy: busyKey == "hotspot-up", disabled: busyKey != nil) {
                        confirmKind = .hotspotUp
                    }
                }
            }
            if known, net.text("mode") == "hotspot" {
                Button("关闭鸭子热点（切回已保存 WiFi）") { confirmKind = .hotspotDown(ssid: nil) }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .disabled(busyKey != nil)
            }
            if let scanError { InlineMessage(text: scanError) }
            if networks.isEmpty {
                if !scanning {
                    Text("暂无网络").foregroundStyle(.secondary)
                }
            } else {
                ForEach(Array(networks.enumerated()), id: \.offset) { _, n in
                    networkRow(n)
                    Divider()
                }
            }
        }
    }

    @ViewBuilder
    private func networkRow(_ n: [String: JSONValue]) -> some View {
        let ssid = n.text("ssid") ?? ""
        let security = n.text("security") ?? n.text("sec") ?? ""
        let signal = n.int("signal")
        let saved = n.flag("saved")
        let isCurrent = ssid == currentSSID
        let isSelected = selectedSSID == ssid
        let open = security.isEmpty || security.lowercased() == "open" || security == "无"
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(ssid.isEmpty ? "（隐藏网络）" : ssid).font(.subheadline.weight(.semibold))
                    Text([security.isEmpty ? "未知加密" : security, saved ? "已保存" : nil, signal.map { "信号 \($0)" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                if isCurrent { Pill(text: "正在用", color: .green) }
                if saved && !isCurrent {
                    Button("忘掉") {
                        confirmKind = .forget(ssid: ssid)
                    }
                    .buttonStyle(SoftActionButtonStyle(tint: .red))
                    .disabled(busyKey != nil)
                }
                Button(isSelected ? "收起" : "连接") {
                    if isSelected { selectedSSID = nil; psk = "" }
                    else { selectedSSID = ssid; psk = "" }
                }
                .buttonStyle(SoftActionButtonStyle(tint: .blue))
                .disabled(busyKey != nil || ssid.isEmpty)
            }
            if isSelected {
                VStack(alignment: .leading, spacing: 8) {
                    if open {
                        Text("开放网络").foregroundStyle(.secondary)
                    } else {
                        LabeledTextField(label: "WiFi 密码", text: $psk, placeholder: "输入 WiFi 密码", secure: true)
                    }
                    ActionButton(title: "连接到「\(ssid)」", systemImage: "wifi", tint: .green, prominent: true,
                                 busy: busyKey == "connect-\(ssid)", disabled: busyKey != nil) {
                        confirmKind = .connect(ssid: ssid)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - 确认文案

    private var confirmTitle: String {
        switch confirmKind {
        case .connect(let ssid): return "断开当前网络并连接「\(ssid)」？"
        case .hotspotUp: return "切换到鸭子自己的热点？"
        case .hotspotDown(let ssid): return "关闭鸭子热点\(ssid.map { "并切回「\($0)」" } ?? "")？"
        case .forget(let ssid): return "忘掉已保存的「\(ssid)」？"
        case nil: return ""
        }
    }

    private var confirmButton: String {
        switch confirmKind {
        case .connect: return "断开并连接"
        case .hotspotUp: return "切到热点"
        case .hotspotDown: return "关闭热点并切换"
        case .forget: return "忘掉"
        case nil: return "确定"
        }
    }

    private var confirmMessage: String {
        switch confirmKind {
        case .connect:
            return "手机当前连接会断开。连接成功后请把手机连到与鸭子相同的 WiFi，或把本 App 的服务器地址改为鸭子在新网络中的地址。"
        case .hotspotUp:
            return "鸭子会关闭当前 WiFi 并开启自己的热点 \(hotspotSSID)。手机会断开，请把手机 WiFi 连到 \(hotspotSSID)（密码 \(hotspotPSK)），然后打开 \(hotspotURL)。"
        case .hotspotDown(let ssid):
            return "鸭子会关闭热点并尝试连接保存的 WiFi\(ssid.map { "「\($0)」" } ?? "")。手机会断开；如果失败，热体会自动恢复，重新连上 \(hotspotSSID) 即可查看原因。"
        case .forget:
            return "只删除鸭子里保存的 WiFi 密码，不影响其它网络。"
        case nil:
            return ""
        }
    }

    private func runConfirmed(_ action: ConfirmKind?) {
        guard let action, busyKey == nil else { return }
        switch action {
        case .connect(let ssid):
            let pass = psk
            busyKey = "connect-\(ssid)"
            message = nil
            Task {
                let r = await client.cmd("net.op", [
                    "op": "connect", "ssid": .string(ssid), "psk": .string(pass)
                ], timeout: 25)
                busyKey = nil
                selectedSSID = nil
                psk = ""
                if r.ok {
                    messageOK = true
                    message = r.message == "开始切换" ? "开始切换网络；手机连接可能很快断开" : r.message
                    client.notify("已发送连接 WiFi 指令")
                } else {
                    messageOK = false
                    message = "连接没开始：\(r.message)"
                    client.notifyResult(r)
                }
            }
        case .hotspotUp:
            busyKey = "hotspot-up"
            message = nil
            Task {
                let r = await client.cmd("net.op", ["op": "hotspot-up"], timeout: 25)
                busyKey = nil
                if r.ok {
                    messageOK = true
                    message = "正在切换到鸭子热点 \(hotspotSSID)；手机断开后请连到该热点并访问 \(hotspotURL)"
                    client.notify("正在切换到鸭子热点")
                } else {
                    messageOK = false
                    message = "没能开启热点：\(r.message)"
                    client.notifyResult(r)
                }
            }
        case .hotspotDown(let ssid):
            busyKey = "hotspot-down"
            message = nil
            Task {
                var args: [String: JSONValue] = ["op": "hotspot-down"]
                if let ssid, !ssid.isEmpty { args["ssid"] = .string(ssid) }
                let r = await client.cmd("net.op", args, timeout: 25)
                busyKey = nil
                if r.ok {
                    messageOK = true
                    message = "正在关闭热点并切回 WiFi\(ssid.map { "「\($0)」" } ?? "")；手机会断开"
                } else {
                    messageOK = false
                    message = "没能切换：\(r.message)"
                    client.notifyResult(r)
                }
            }
        case .forget(let ssid):
            busyKey = "forget-\(ssid)"
            message = nil
            Task {
                let r = await client.cmd("net.op", ["op": "forget", "ssid": .string(ssid)], timeout: 20)
                busyKey = nil
                if r.ok {
                    messageOK = true
                    message = "已忘掉「\(ssid)」"
                    await scan()
                } else {
                    messageOK = false
                    message = "没忘掉：\(r.message)"
                    client.notifyResult(r)
                }
            }
        }
    }

    // MARK: - 数据

    private func scan() async {
        guard !scanning else { return }
        scanning = true
        scanError = nil
        let r = await client.cmd("net.op", ["op": "scan"], timeout: 30)
        scanning = false
        if r.ok, let data = r.data?.objectValue {
            networks = data.list("networks").compactMap(\.objectValue)
            cached = data.flag("cached")
            scanAt = data.num("scan_at")
        } else {
            scanError = r.message
        }
    }

    private func refreshNetAndScan() async {
        await client.refreshSession()
        await scan()
    }

    private func modeLabel(_ mode: String?) -> String {
        switch mode {
        case "hotspot": return "鸭子热点"
        case "wifi": return "已连 WiFi"
        case nil: return "未知"
        default: return mode ?? "未知"
        }
    }
}
