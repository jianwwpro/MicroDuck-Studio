import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var client: StudioClient
    @Binding var selectedTab: Int

    @State private var resetToken = 0
    @State private var busyAction: String?
    @State private var onboardingExpanded = false
    @State private var pendingMark: PendingMark?
    @State private var modelBusy = false
    @State private var modelMessage: String?
    @State private var modelMessageOK = true

    private struct PendingMark: Identifiable {
        let id = UUID()
        let step: String
        let op: String
        let ask: String
    }

    private var st: StudioState? { client.state }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                stage
                quickActions
                telemetryGrid
                onboardingCard
                todoCard
                aboutCard
                RawJSONDisclosure(title: "完整 state（调试）", value: st.map { .object($0.raw) })
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable {
            _ = await client.refreshSession()
            await client.backfillLogs()
        }
        .confirmationDialog("确认标记这一步？", isPresented: Binding(
            get: { pendingMark != nil },
            set: { if !$0 { pendingMark = nil } }
        ), titleVisibility: .visible, presenting: pendingMark) { mark in
            Button(mark.op == "skip" ? "仍然跳过" : "仍然标为已完成", role: mark.op == "skip" ? .destructive : nil) {
                Task { await sendMark(op: mark.op, step: mark.step, confirmed: true) }
                pendingMark = nil
            }
            Button("取消", role: .cancel) { pendingMark = nil }
        } message: { mark in
            Text(mark.ask)
        }
    }

    // MARK: - 舞台

    private var stage: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.08, green: 0.11, blue: 0.18), Color(red: 0.16, green: 0.20, blue: 0.30)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Duck3DView(joints: st?.joints ?? [], gravity: st?.gravity, resetToken: resetToken,
                       modelRevision: client.modelRevision)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let st {
                            HStack(spacing: 6) {
                                Image(systemName: st.posture.symbol).font(.caption.weight(.bold))
                                Text(st.posture.label).font(.caption.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(st.posture.tint.opacity(0.85), in: Capsule())
                            if let g = st.gravity {
                                Text(gravityText(g))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.82))
                            }
                            if let tilt = st.tiltDeg {
                                Text("机身倾角 \(Format.fixed(tilt, 1, unit: "°"))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.82))
                            }
                        } else {
                            Pill(text: client.connection.isOpen ? "等待状态…" : client.connection.label, color: .orange)
                        }
                    }
                    Spacer()
                    Button {
                        resetToken += 1
                    } label: {
                        Image(systemName: "viewfinder")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(9)
                            .background(.white.opacity(0.16), in: Circle())
                    }
                    .accessibilityLabel("回正 3D 视角")
                }
                Spacer()
                HStack(spacing: 8) {
                    if let name = st?.duckLabel, !name.isEmpty {
                        Label(name, systemImage: "bird.fill").font(.caption2.weight(.semibold))
                    } else if let build = st?.build, !build.isEmpty {
                        Label(build, systemImage: "shippingbox.fill").font(.caption2.monospaced())
                    }
                    Spacer()
                    if st?.startingLong == true {
                        Label("启动偏久", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    if let hz = st?.loopHz {
                        Text("\(Format.fixed(hz, 1)) Hz").font(.caption2.monospacedDigit())
                    }
                }
                .foregroundStyle(.white.opacity(0.75))
            }
            .padding(12)

            if client.connection != .open, st == nil {
                VStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text(client.connection == .connecting ? "正在连接鸭子…" : "还没收到实时状态")
                        .font(.caption).foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .frame(height: 330)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private func gravityText(_ g: [Double]) -> String {
        guard g.count == 3 else { return "" }
        return String(format: "重力 %.2f, %.2f, %.2f", g[0], g[1], g[2])
    }

    // MARK: - 快捷动作

    private var quickActions: some View {
        StudioCard("常用操作", systemImage: "bolt.fill") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ActionButton(title: "站起来", systemImage: "figure.stand", tint: .green,
                             busy: busyAction == "stand", disabled: busyAction != nil) {
                    run("stand", label: "站起") { await client.padOp("stand", timeout: 25) }
                }
                ActionButton(title: "坐下", systemImage: "chair.lounge", tint: .blue,
                             busy: busyAction == "sit", disabled: busyAction != nil) {
                    run("sit", label: "坐下") { await client.padOp("sit", timeout: 20) }
                }
                ActionButton(title: "停止动作", systemImage: "stop.fill", tint: .orange,
                             busy: busyAction == "stop", disabled: busyAction != nil) {
                    run("stop", label: "停止") { await client.padOp("stop", timeout: 5) }
                }
                ActionButton(title: st?.autonomous == true ? "暂停自主" : "开始自主", systemImage: "sparkles",
                             tint: .purple, busy: busyAction == "auto", disabled: busyAction != nil) {
                    let target = !(st?.autonomous ?? false)
                    run("auto", label: target ? "开始自主" : "暂停自主") { await client.autonomous(target) }
                }
            }
        }
    }

    private func run(_ id: String, label: String, _ work: @escaping () async -> CommandResult) {
        guard busyAction == nil else { return }
        busyAction = id
        Task {
            let result = await work()
            busyAction = nil
            client.notifyResult(result)
        }
    }

    // MARK: - 仪表

    private var telemetryGrid: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            TelemetryTile(title: "姿势", value: st?.posture.label ?? "—",
                          detail: st.map { "\($0.mode) · \($0.phase)" } ?? "没有状态",
                          systemImage: st?.posture.symbol ?? "circle", tint: st?.posture.tint ?? .secondary)
            TelemetryTile(title: "电池", value: batteryValue,
                          detail: batteryDetail, systemImage: "battery.75percent", tint: batteryTint)
            TelemetryTile(title: "舵机", value: servoValue,
                          detail: st?.hottestServo.map { "最热 \($0)" } ?? "—",
                          systemImage: "slider.horizontal.3", tint: (st?.servosOnline ?? 0) > 0 ? .green : .secondary)
            TelemetryTile(title: "IMU", value: st?.imuStatusLabel ?? "—",
                          detail: st?.imuSource.map { "来源 \($0)" } ?? "—",
                          systemImage: "gyroscope", tint: st?.imuStatus == "ok" ? .green : .orange)
            TelemetryTile(title: "控制循环", value: st?.loopHz.map { "\(Format.fixed($0, 1)) Hz" } ?? "—",
                          detail: st?.loopMissed.map { "错过 \($0) 拍" } ?? "—",
                          systemImage: "waveform.path.ecg", tint: .blue)
            TelemetryTile(title: "手柄 / 遥控", value: st?.padConnected == true ? (st?.padName ?? "已连接") : (client.pad?.mode ?? "未连接"),
                          detail: st?.padDriver ?? client.pad?.motionState ?? "—",
                          systemImage: "gamecontroller", tint: st?.padConnected == true ? .green : .secondary)
            TelemetryTile(title: "CPU", value: st?.cpuTemp.map { Format.fixed($0, 1, unit: "°C") } ?? "—",
                          detail: st?.cpuLimited == true ? "已限频" : (st?.cpuThrottled == true ? "过热降频" : "正常"),
                          systemImage: "cpu", tint: st?.cpuHot == true ? .red : .teal)
            TelemetryTile(title: "网络", value: netSummary,
                          detail: st?.netKnown == true ? "net.known" : "还没读到",
                          systemImage: "wifi", tint: st?.netKnown == true ? .indigo : .secondary)
        }
    }

    private var batteryValue: String {
        if let pct = st?.batteryPct { return "\(Int(pct.rounded()))%" }
        if let v = st?.batteryVolts { return Format.fixed(v, 2, unit: " V") }
        return "—"
    }

    private var batteryDetail: String? {
        guard let st else { return nil }
        var parts: [String] = []
        if let v = st.batteryVolts, st.batteryPct != nil { parts.append(Format.fixed(v, 2, unit: " V")) }
        if let mode = st.batteryMode { parts.append(mode) }
        return parts.isEmpty ? st.batteryWhy : parts.joined(separator: " · ")
    }

    private var batteryTint: Color {
        guard let pct = st?.batteryPct else { return .secondary }
        if pct <= 15 { return .red }
        if pct <= 30 { return .orange }
        return .green
    }

    private var servoValue: String {
        guard let on = st?.servosOnline, let total = st?.servosTotal else { return "—" }
        return "\(on) / \(total)"
    }

    private var netSummary: String {
        guard let net = st?.net, st?.netKnown == true else { return "—" }
        if let ssid = net.text("ssid") { return ssid }
        return net.text("mode") ?? "已连接"
    }

    // MARK: - 上手清单

    @ViewBuilder
    private var onboardingCard: some View {
        if let onboarding = st?.onboarding {
            let rows = onboarding.rows
            StudioCard("上手清单", systemImage: "checklist") {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: onboarding.headerOK ? "checkmark.seal.fill" : "info.circle.fill")
                        .foregroundStyle(onboarding.headerOK ? .green : .orange)
                    Text(onboarding.headerText.isEmpty ? "准备情况" : onboarding.headerText)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if onboarding.allDone && onboarding.headerOK {
                        Pill(text: "全部完成", color: .green, systemImage: "checkmark")
                    }
                }

                let visible = onboarding.allDone && onboarding.headerOK && !onboardingExpanded ? [] : rows
                if !visible.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, row in
                            onboardingRow(row, number: index + 1)
                            if index < visible.count - 1 { Divider() }
                        }
                    }
                }

                HStack(spacing: 8) {
                    NavigationLink {
                        CalibrationView()
                    } label: {
                        Label("去标定 / 写进主程序", systemImage: "wrench.and.screwdriver.fill")
                    }
                    .buttonStyle(SoftActionButtonStyle(tint: .blue))
                    if onboarding.allDone && onboarding.headerOK {
                        Button(onboardingExpanded ? "收起" : "展开 6 步") { onboardingExpanded.toggle() }
                            .buttonStyle(SoftActionButtonStyle(tint: .secondary))
                    }
                }
            }
        }
    }

    private func onboardingRow(_ row: OnboardingRow, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: row.stateSymbol).foregroundStyle(row.tint).font(.subheadline)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("\(number). \(row.title)").font(.subheadline.weight(.semibold))
                        Text(row.stateLabel).font(.caption2.weight(.semibold)).foregroundStyle(row.tint)
                    }
                }
                Spacer(minLength: 0)
            }
            if row.state != "ok" || row.marked != nil {
                HStack(spacing: 6) {
                    if let marked = row.marked {
                        Button(marked == "skip" ? "取消跳过" : "取消已完成") {
                            let op = marked == "skip" ? "unskip" : "undone"
                            Task { await sendMark(op: op, step: row.id, confirmed: true) }
                        }
                        .buttonStyle(SoftActionButtonStyle(tint: .orange))
                    } else {
                        Button("已完成") { requestMark(row, kind: "done") }
                            .buttonStyle(SoftActionButtonStyle(tint: .green))
                        Button("跳过") { requestMark(row, kind: "skip") }
                            .buttonStyle(SoftActionButtonStyle(tint: .secondary))
                    }
                }
                .font(.caption)
            }
        }
        .padding(.vertical, 8)
    }

    private func requestMark(_ row: OnboardingRow, kind: String) {
        if let ask = row.ask(kind), !ask.isEmpty {
            pendingMark = PendingMark(step: row.id, op: kind, ask: ask)
        } else {
            Task { await sendMark(op: kind, step: row.id, confirmed: false) }
        }
    }

    private func sendMark(op: String, step: String, confirmed: Bool) async {
        var args: [String: JSONValue] = ["op": .string(op), "step": .string(step)]
        if confirmed { args["confirmed"] = true }
        let result = await client.cmd("onboard.op", args, timeout: 8)
        client.notifyResult(result)
    }

    // MARK: - 待办

    @ViewBuilder
    private var todoCard: some View {
        let todos = st?.todo ?? []
        if !todos.isEmpty {
            StudioCard("需要注意", systemImage: "exclamationmark.triangle.fill") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(todos) { item in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: item.isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(item.isError ? .red : .orange)
                                .font(.caption)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.msg).font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 关于 / 连接

    private var aboutCard: some View {
        StudioCard("这台鸭子", systemImage: "info.circle") {
            InfoRow(label: "服务器", value: client.serverURLString, systemImage: "network")
            InfoRow(label: "Studio 版本", value: client.serverVersion.isEmpty ? "—" : client.serverVersion, systemImage: "shippingbox")
            InfoRow(label: "主程序", value: st?.build ?? "—", systemImage: "cpu")
            InfoRow(label: "3D 模型", value: DuckModelStore.summary, systemImage: "cube.transparent")
            if let modelMessage {
                InlineMessage(text: modelMessage, isError: !modelMessageOK)
            }
            HStack(spacing: 8) {
                ActionButton(title: "同步模型", systemImage: "arrow.down.circle.fill", tint: .blue,
                             busy: modelBusy, disabled: modelBusy || client.connection != .open || client.demoMode) {
                    syncModel()
                }
                ActionButton(title: "恢复内置", systemImage: "arrow.uturn.backward", tint: .orange,
                             disabled: modelBusy) {
                    restoreModel()
                }
            }
            NavigationLink {
                LogsDiagnosticsView()
            } label: {
                Label("日志与诊断", systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(SoftActionButtonStyle(tint: .blue))
        }
    }

    private func syncModel() {
        guard !modelBusy else { return }
        modelBusy = true
        modelMessage = nil
        Task {
            let err = await client.syncModelFromStudio()
            modelBusy = false
            if let err {
                modelMessageOK = false
                modelMessage = "同步失败：\(err)"
            } else {
                modelMessageOK = true
                modelMessage = "已从 Studio 同步并启用当前 3D 模型（\(DuckModelStore.summary)）。"
                client.notify("3D 模型已更新")
            }
        }
    }

    private func restoreModel() {
        guard !modelBusy else { return }
        client.restoreBundledModel()
        modelMessageOK = true
        modelMessage = "已清除 Studio 模型缓存，恢复使用 App 内置官方模型。"
        client.notify("已恢复内置 3D 模型")
    }

}
