import SwiftUI
import GameController

struct GamepadView: View {
    @EnvironmentObject var client: StudioClient
    @ObservedObject private var gamepad = GamepadManager.shared

    @State private var mode = "drive"
    @State private var left = CGPoint.zero
    @State private var right = CGPoint.zero
    @State private var driving = false
    @State private var seq = 0
    @State private var busyKey: String?
    @State private var lastStickAt = Date.distantPast
    @State private var tick = 0

    private var st: StudioState? { client.state }
    private var posture: Posture { st?.posture ?? .unknown }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                guidance
                remoteCard
                actionCard
                physicalCard
                RawJSONDisclosure(title: L("手柄快照（pad）"), value: client.pad.map { .object($0.raw) })
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            client.setPadVisible(true)
            Task { await enterPage() }
        }
        .onDisappear {
            client.setPadVisible(false)
            Task { await leavePage() }
        }
        .onChange(of: mode) { _, newMode in
            sendSeq(["op": "mode", "mode": .string(newMode)])
        }
        .task(id: driving) {
            guard driving else { return }
            while !Task.isCancelled && driving {
                await stepLoop()
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    // MARK: - 状态提示

    private var guidance: some View {
        let (kind, text): (Banner.Kind, String) = {
            guard client.connection.isOpen else { return (.warn, L("还没连上 Studio，摇杆暂时发不出去。")) }
            switch posture {
            case .walking: return (.ok, L("正在走：松开摇杆会停下并站稳。"))
            case .policy: return (.ok, L("策略已启动：推左摇杆走路，右摇杆转身。"))
            case .holding: return (.warn, L("站着但走路策略没启动，推摇杆不会动。先点「开始走」。"))
            case .sitting: return (.warn, L("鸭子坐着：先点「站起来」，站稳后再「开始走」。"))
            case .limp: return (.warn, L("已卸力或急停：先扶稳并点「站起来」。"))
            case .starting, .homing: return (.info, L("主程序正在启动或回站姿，请稍等。"))
            case .servoSession: return (.warn, L("正在调舵机：先离开舵机页并交还主程序。"))
            case .commissioning: return (.warn, L("标定模式：不能用手柄遥控走路。"))
            default: return (.info, L("当前姿势：%@。", String(describing: posture.label)))
            }
        }()
        return Banner(kind: kind, text: text)
    }

    // MARK: - 遥控摇杆

    private var remoteCard: some View {
        StudioCard(L("遥控"), systemImage: "gamecontroller.fill", trailing: AnyView(
            Pill(text: driving ? L("遥控已开启") : L("未开启"), color: driving ? .green : .secondary,
                 systemImage: driving ? "dot.radiowaves.left.and.right" : "pause.fill")
        )) {
            Picker(L("摇杆模式"), selection: $mode) {
                Text(L("走路")).tag("drive")
                Text(L("转头")).tag("head")
            }
            .pickerStyle(.segmented)

            HStack(spacing: 16) {
                VirtualJoystick(value: $left, caption: mode == "drive" ? L("左摇杆 · 走") : L("左摇杆 · 抬头低头"))
                VirtualJoystick(value: $right, caption: mode == "drive" ? L("右摇杆 · 转身") : L("右摇杆 · 歪头"))
            }
            .frame(maxWidth: .infinity)

            ActionButton(title: driving ? L("关闭遥控（先刹车）") : L("开启遥控"),
                         systemImage: driving ? "stop.circle.fill" : "play.circle.fill",
                         tint: driving ? .orange : .green, prominent: true) {
                Task { driving ? await leaveDrive() : await enterDrive() }
            }
        }
    }

    // MARK: - 动作键

    private var actionCard: some View {
        StudioCard(L("站住与动作"), systemImage: "figure.walk.motion") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                padButton("stand", L("站起来"), "figure.stand", .green, timeout: 25)
                padButton("sit", L("坐下"), "chair.lounge", .blue, timeout: 20)
                padButton("walk", L("开始走"), "figure.walk", .teal, timeout: 20)
                padButton("stop", L("停止策略"), "stop.fill", .orange, timeout: 8)
                padButton("step", L("走一小步"), "shoeprints.fill", .indigo, timeout: 25)
                padButton("walk_stop", L("停下站好"), "hand.raised.fill", .brown, timeout: 8)
            }
            Divider()
            Text(L("技能与声音")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                padButton("skill:roulade", L("前滚翻"), "arrow.triangle.2.circlepath", .purple) {
                    await client.padOp("skill", ["name": "roulade"], timeout: 20)
                }
                padButton("skill:ground_pick", L("低头捡东西"), "arrow.down.to.line", .purple) {
                    await client.padOp("skill", ["name": "ground_pick"], timeout: 20)
                }
                padButton("sound:chirp", L("叫一声"), "speaker.wave.2.fill", .pink) {
                    await client.padOp("sound", ["tag": "chirp"], timeout: 12)
                }
                padButton("sound:greet", L("打招呼"), "hand.wave.fill", .pink) {
                    await client.padOp("sound", ["tag": "greet"], timeout: 12)
                }
            }
        }
    }

    @ViewBuilder
    private func padButton(_ key: String, _ title: String, _ icon: String, _ tint: Color,
                           timeout: TimeInterval = 15,
                           _ custom: (() async -> CommandResult)? = nil) -> some View {
        ActionButton(title: title, systemImage: icon, tint: tint, busy: busyKey == key, disabled: busyKey != nil) {
            guard busyKey == nil else { return }
            busyKey = key
            Task {
                let result: CommandResult
                if let custom {
                    result = await custom()
                } else if key == "step" {
                    result = await runStepOnce()
                } else {
                    result = await client.padOp(key, timeout: timeout)
                }
                busyKey = nil
                client.notifyResult(result)
            }
        }
    }

    // MARK: - 本地实体手柄

    private var physicalCard: some View {
        StudioCard(L("手机连的实体手柄"), systemImage: "gamepad") {
            HStack(spacing: 10) {
                Image(systemName: gamepad.isConnected ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right")
                    .foregroundStyle(gamepad.isConnected ? .green : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(gamepad.isConnected ? (gamepad.name.isEmpty ? L("手柄已连接") : gamepad.name) : L("未检测到实体手柄"))
                        .font(.subheadline.weight(.semibold))
                    if gamepad.isConnected {
                        Text(String(format: L("左 %.2f, %.2f · 右 %.2f, %.2f"), gamepad.lx, gamepad.ly, gamepad.rx, gamepad.ry))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            if !gamepad.isConnected {
                ActionButton(title: L("搜索无线手柄"), systemImage: "antenna.radiowaves.left.and.right", tint: .blue) {
                    gamepad.startDiscovery()
                    client.notify(L("正在搜索附近的手柄…"))
                }
            }
        }
    }

    // MARK: - 逻辑

    private func sendSeq(_ base: [String: JSONValue]) {
        seq += 1
        var args = base
        args["seq"] = .number(Double(seq))
        Task { _ = await client.cmd("pad.op", args, timeout: 5) }
    }

    private func enterPage() async {
        guard client.connection.isOpen else { return }
        _ = await client.padOp("drive", ["open": true], timeout: 8)
    }

    private func leavePage() async {
        driving = false
        guard client.connection.isOpen else { return }
        sendSeq(["op": "stop"])
        _ = await client.padOp("drive", ["on": false], timeout: 8)
    }

    private func enterDrive() async {
        guard client.connection.isOpen else {
            client.notify(L("还没连上 Studio"))
            return
        }
        let result = await client.padOp("drive", ["open": true], timeout: 8)
        guard result.ok else {
            client.notifyResult(result)
            return
        }
        driving = true
        lastStickAt = Date.distantPast
        sendSeq(["op": "mode", "mode": .string(mode)])
        client.notify(L("遥控已开启：推摇杆前先确认鸭子已站好并启动走路策略"))
    }

    private func leaveDrive() async {
        driving = false
        left = .zero
        right = .zero
        sendSeq(["op": "stop"])
        let result = await client.padOp("drive", ["on": false], timeout: 8)
        if !result.ok { client.notifyResult(result) } else { client.notify(L("已停止遥控")) }
    }

    private func stepLoop() async {
        // 实体手柄按键映射
        for event in gamepad.consumeButtonEvents() where event.pressed {
            switch event.button {
            case "a": trigger("stand")
            case "b": trigger("sit")
            case "x": trigger("walk")
            case "y": trigger("stop")
            default: break
            }
        }

        // 虚拟摇杆和实体手柄合成
        let lx = clamp(left.x + gamepad.lx)
        let ly = clamp(left.y + gamepad.ly)
        let rx = clamp(right.x + gamepad.rx)
        let ry = clamp(right.y + gamepad.ry)
        let active = abs(lx) > 0.02 || abs(ly) > 0.02 || abs(rx) > 0.02 || abs(ry) > 0.02
        let now = Date()

        if active {
            if posture != .policy && posture != .walking {
                // 后端会拒绝或丢掉，不用 10Hz 刷请求；界面已有文字提示。
                if now.timeIntervalSince(lastStickAt) > 1.0 {
                    lastStickAt = now
                    client.notify(guidanceTextForBlocked)
                }
                return
            }
            if now.timeIntervalSince(lastStickAt) >= 0.095 {
                lastStickAt = now
                sendSticks(lx: lx, ly: ly, rx: rx, ry: ry)
            }
        }

        // 转头模式每秒续命
        tick += 1
        if tick % 10 == 0 && mode != "drive" {
            sendSeq(["op": "mode", "mode": .string(mode), "hb": true])
        }
    }

    private var guidanceTextForBlocked: String {
        switch posture {
        case .holding: return L("还没启动走路策略：先点「开始走」")
        case .sitting: return L("坐着不能走：先点「站起来」")
        case .limp: return L("已卸力：先扶稳并站起来")
        default: return L("现在不能遥控移动（%@）", String(describing: posture.label))
        }
    }

    private func sendSticks(lx: Double, ly: Double, rx: Double, ry: Double) {
        seq += 1
        let args: [String: JSONValue] = [
            "op": "sticks", "mode": .string(mode),
            "lx": .number(clamp(lx)), "ly": .number(clamp(ly)),
            "rx": .number(clamp(rx)), "ry": .number(clamp(ry)),
            "seq": .number(Double(seq))
        ]
        let name = "pad.op"
        Task { _ = await client.cmd(name, args, timeout: 5) }
    }

    private func trigger(_ op: String) {
        let name = "pad.op"
        Task { _ = await client.cmd(name, ["op": .string(op)], timeout: 20) }
    }

    private func clamp(_ v: Double) -> Double { max(-1, min(1, v)) }

    /// 走一小步：先确保策略在跑（必要时先站起 / 开始走），再推 0.8 秒前进并停。
    private func runStepOnce() async -> CommandResult {
        if posture == .sitting || posture == .limp {
            let stand = await client.padOp("stand", timeout: 25)
            if !stand.ok && posture != .policy && posture != .walking { return stand }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        if posture != .policy && posture != .walking {
            let walk = await client.padOp("walk", timeout: 20)
            if !walk.ok { return walk }
            // 等策略进入 policy / walking，最多约 6 秒
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 300_000_000)
                if client.state?.posture == .policy || client.state?.posture == .walking { break }
            }
        }
        seq += 1
        let forward: [String: JSONValue] = [
            "op": "sticks", "mode": "drive", "lx": 0, "ly": 0.65, "rx": 0, "ry": 0,
            "seq": .number(Double(seq))
        ]
        let push = await client.cmd("pad.op", forward, timeout: 5)
        if !push.ok && push.reason?.contains("dropped") != true { return push }
        try? await Task.sleep(nanoseconds: 800_000_000)
        return await client.padOp("stop", timeout: 6)
    }
}

// MARK: - 虚拟摇杆

struct VirtualJoystick: View {
    @Binding var value: CGPoint
    let caption: String

    @State private var dragging = false

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                let radius = side / 2 * 0.68
                ZStack {
                    Circle()
                        .fill(Color(.secondarySystemGroupedBackground))
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
                    // 十字刻度
                    Rectangle().fill(Color.primary.opacity(0.06)).frame(width: side * 0.65, height: 1)
                    Rectangle().fill(Color.primary.opacity(0.06)).frame(width: 1, height: side * 0.65)
                    Circle()
                        .fill(dragging ? Color.accentColor.opacity(0.9) : Color.accentColor.opacity(0.65))
                        .frame(width: side * 0.36, height: side * 0.36)
                        .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
                        .offset(x: CGFloat(value.x) * radius, y: CGFloat(value.y) * radius)
                        .animation(.interactiveSpring(response: 0.18, dampingFraction: 0.8), value: value)
                }
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { gesture in
                            dragging = true
                            let dx = gesture.location.x - geo.size.width / 2
                            let dy = gesture.location.y - geo.size.height / 2
                            let len = max(0.0001, hypot(dx, dy))
                            let clamped = min(len, radius)
                            value = CGPoint(x: Double(dx / len * clamped / radius),
                                            y: Double(dy / len * clamped / radius))
                        }
                        .onEnded { _ in
                            dragging = false
                            value = .zero
                        }
                )
                .accessibilityElement()
                .accessibilityLabel(caption)
                .accessibilityValue(String(format: "x %.2f, y %.2f", value.x, value.y))
            }
            .frame(height: 150)
            Text(caption).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
