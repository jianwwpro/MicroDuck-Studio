import SwiftUI

/// 舵机页：进入自动 `servo.open` 接管总线，离开发 `servo.close {if_idle:true}`。
struct ServosView: View {
    @EnvironmentObject var client: StudioClient
    @State private var busyKey: String?
    @State private var openError: String?
    @State private var poses: [JSONValue] = []
    @State private var saveName = ""
    @State private var rawArgs = "{\n  \"op\": \"poses\"\n}"

    @State private var numberingFound: [JSONValue]?
    @State private var numberingMissing: [Int] = []
    @State private var numberingFrom = ""
    @State private var numberingTo = ""
    @State private var numberingNote: String?
    @State private var numberingNoteOK = true
    @State private var pendingSetID: PendingSetID?

    private struct PendingSetID: Identifiable {
        let id = UUID()
        let from: Int
        let to: Int
        let ask: String
    }

    private static let standardPositions: [(id: Int, name: String)] = [
        (10, L("右髋偏航")), (11, L("右髋横滚")), (12, L("右髋俯仰")), (13, L("右膝")), (14, L("右踝")),
        (20, L("左髋偏航")), (21, L("左髋横滚")), (22, L("左髋俯仰")), (23, L("左膝")), (24, L("左踝")),
        (30, L("颈部俯仰")), (31, L("头部俯仰")), (32, L("头部偏航")), (33, L("头部横滚")), (34, L("嘴巴"))
    ]

    private var snap: ServoSnapshot? { client.servo }
    private var isOpen: Bool { snap?.isOpen == true }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                safety
                stateCard
                officialCard
                numberingCard
                torqueCard
                poseCard
                rowsCard
                RawCommandCard(title: L("舵机原始指令（servo.op）"),
                               hint: L("例如 {\"op\":\"timing\",\"id\":20}、{\"op\":\"write_reg\",\"id\":20,\"reg\":64,\"value\":0}。完整参数以官方 servo_ops 为准。"),
                               buttonTitle: L("发送 servo.op"), text: $rawArgs) { json in
                    await client.cmd("servo.op", json.objectValue ?? [:], timeout: 30)
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear { Task { await openServos() } }
        .onDisappear {
            Task { _ = await client.servoClose(ifIdle: true) }
        }
        .confirmationDialog(L("确认写入舵机 ID？"), isPresented: Binding(
            get: { pendingSetID != nil },
            set: { if !$0 { pendingSetID = nil } }
        ), titleVisibility: .visible, presenting: pendingSetID) { pending in
            Button(L("把 %@ 号改成 %@ 号", String(describing: pending.from), String(describing: pending.to)), role: .destructive) {
                Task { await writeServoID(from: pending.from, to: pending.to) }
                pendingSetID = nil
            }
            Button(L("取消"), role: .cancel) { pendingSetID = nil }
        } message: { pending in
            Text(pending.ask)
        }
    }

    private var safety: some View {
        Banner(kind: .warn, text: L("真实机器人安全提示"),
               detail: L("接管总线可能让舵机突然运动。请先扶稳鸭子、清空周围空间；右上角「卸力」始终可用。"))
    }

    @ViewBuilder
    private var stateCard: some View {
        let s = snap
        StudioCard(L("总线状态"), systemImage: "bolt.horizontal.circle", trailing: AnyView(
            Pill(text: (s?.isOpen ?? false) ? L("已接管") : (s?.state ?? "closed"),
                 color: (s?.isOpen ?? false) ? .green : .orange,
                 systemImage: (s?.isOpen ?? false) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
        )) {
            if let openError {
                InlineMessage(text: openError, isError: true)
            }
            if let s {
                InfoRow(label: L("状态"), value: s.state, systemImage: "circle.fill")
                InfoRow(label: L("端口 / 来源"), value: (s.port ?? "—") + (s.source.map { " · \($0)" } ?? ""), systemImage: "cable.connector")
                InfoRow(label: L("在线舵机"), value: "\(s.online ?? 0) / \(s.total ?? 15)", systemImage: "slider.horizontal.3")
                InfoRow(label: L("平均电压"), value: s.avgVolts.map { Format.fixed($0, 2, unit: " V") } ?? "—", systemImage: "battery.50")
                InfoRow(label: L("估算电量"), value: s.batteryPct.map { Format.fixed($0, 0, unit: "%") } ?? "—", systemImage: "battery.75")
                InfoRow(label: L("空闲 / 占用"), value: s.idle ? L("空闲") : L("有操作/保持中"), systemImage: "clock")
                if s.sim { Banner(kind: .info, text: L("当前为模拟 / 演示模式，不会驱动真实舵机。")) }
                if let err = s.error, !err.isEmpty { InlineMessage(text: err) }
            } else {
                EmptyHint(text: client.connection.isOpen ? L("等待舵机快照…") : L("还没连上 Studio"), systemImage: "bolt.slash")
            }
            HStack(spacing: 8) {
                ActionButton(title: isOpen ? L("重新接管") : L("打开舵机总线"), systemImage: "power",
                             tint: .blue, busy: busyKey == "open", disabled: busyKey != nil) {
                    Task { await openServos() }
                }
                ActionButton(title: L("重新扫描"), systemImage: "arrow.clockwise", tint: .teal,
                             busy: busyKey == "scan", disabled: busyKey != nil || !isOpen) {
                    run("scan") { await client.servoOp(["op": "scan", "ids": "20-24,30-34,10-14"], timeout: 30) }
                }
            }
        }
    }

    private var officialCard: some View {
        StudioCard(L("官方姿势与灵动"), systemImage: "figure.stand") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                officialButton("zero", L("零位 2048"), "scope", .blue)
                officialButton("stand", L("站姿"), "figure.stand", .green)
                officialButton("sit", L("坐姿"), "chair.lounge", .indigo)
                officialButton("fold", L("去折叠（膝限位 88°）"), "arrow.down.right.and.arrow.up.left", .orange)
            }
            HStack(spacing: 8) {
                ActionButton(title: L("灵动：开/关"), systemImage: "sparkles", tint: .purple,
                             busy: busyKey == "idle", disabled: busyKey != nil || !isOpen) {
                    let on = !(snap?.raw.flag("idle_on") ?? snap?.raw.flag("idle") ?? false)
                    run("idle") { await client.servoOp(["op": "idle", "on": .bool(on)], timeout: 15) }
                }
                ActionButton(title: L("停止运动"), systemImage: "stop.fill", tint: .red,
                             busy: busyKey == "stop", disabled: busyKey != nil || !isOpen) {
                    run("stop") { await client.servoOp(["op": "stop"], timeout: 10) }
                }
            }
        }
    }

    // MARK: - 新舵机编号

    private var foundNumberingItems: [[String: JSONValue]] {
        (numberingFound ?? []).compactMap(\.objectValue)
    }

    private var foundServoOptions: [[String: JSONValue]] {
        foundNumberingItems.filter { ($0.text("kind") ?? "servo") == "servo" }
    }

    private var numberingCard: some View {
        StudioCard(L("新舵机编号"), systemImage: "number.circle.fill", trailing: AnyView(
            Pill(text: numberingFound == nil ? L("未扫描") : L("已找到 %@ 颗", String(describing: foundNumberingItems.count)),
                 color: numberingFound == nil ? .secondary : .blue)
        )) {
            Banner(kind: .warn, text: L("一次只接一颗新舵机"),
                   detail: L("改 ID 会写 EEPROM；200 号为 IMU 小板。"))
            ActionButton(title: L("找舵机（扫描 0–253）"), systemImage: "magnifyingglass", tint: .blue,
                         busy: busyKey == "numbering-find", disabled: busyKey != nil || !isOpen) {
                startFindServos()
            }
            if let found = numberingFound {
                if found.isEmpty {
                    Text(L("一颗都没找到：检查舵机线和电池是否接好，确认已接管总线。"))
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("总线上的设备")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 6)], alignment: .leading, spacing: 6) {
                            ForEach(Array(foundNumberingItems.enumerated()), id: \.offset) { _, item in
                                let id = item.int("id") ?? -1
                                let label = numberingItemLabel(item)
                                let color: Color = item.text("kind") == "imu" ? .teal : (item.flag("known") ? .secondary : .orange)
                                Text("\(id) · \(label)")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(color)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                    let freshCount = foundServoOptions.filter { !$0.flag("known") }.count
                    if freshCount > 1 {
                        Text(L("有 %@ 颗还没编号的舵机。编号相同的两颗会一起被改，先确认它们编号各不相同。", String(describing: freshCount)))
                            .font(.caption).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if numberingMissing.isEmpty {
                        Text(L("15 个标准位置都齐了。")).font(.caption).foregroundStyle(.green)
                    } else {
                        Text(L("还缺 %@ 个标准位置：%@", String(describing: numberingMissing.count), String(describing: numberingMissing.map(String.init).joined(separator: "、"))))
                            .font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !foundServoOptions.isEmpty && !numberingMissing.isEmpty {
                        Divider()
                        Picker(L("要改的舵机"), selection: $numberingFrom) {
                            Text(L("选择要改的舵机")).tag("")
                            ForEach(Array(foundServoOptions.enumerated()), id: \.offset) { _, item in
                                let id = item.int("id") ?? -1
                                Text("\(id) · \(numberingItemLabel(item))").tag(String(id))
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(.primary)
                        Picker(L("编成位置"), selection: $numberingTo) {
                            Text(L("选择目标位置")).tag("")
                            ForEach(numberingMissing, id: \.self) { id in
                                Text("\(id) · \(numberingPositionName(id))").tag(String(id))
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(.primary)
                        ActionButton(title: L("写 ID"), systemImage: "pencil.and.outline", tint: .red, prominent: true,
                                     disabled: busyKey != nil || !isOpen || numberingFrom.isEmpty || numberingTo.isEmpty || numberingFrom == numberingTo) {
                            askWriteID()
                        }
                    } else if foundServoOptions.isEmpty && numberingFound != nil {
                        Text(L("只找到 IMU 小板或没有可改的舵机；接上一颗新舵机后再点「找舵机」。"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let note = numberingNote {
                InlineMessage(text: note, isError: !numberingNoteOK)
            }
        }
    }

    private func numberingPositionName(_ id: Int) -> String {
        Self.standardPositions.first(where: { $0.id == id })?.name ?? L("自定义 %@", String(describing: id))
    }

    private func numberingItemLabel(_ item: [String: JSONValue]) -> String {
        if item.text("kind") == "imu" { return L("IMU 小板") }
        let id = item.int("id") ?? -1
        if item.flag("known") { return numberingPositionName(id) }
        return L("还没编号")
    }

    private func startFindServos() {
        guard busyKey == nil else { return }
        busyKey = "numbering-find"
        numberingNote = nil
        Task {
            _ = await findServos(keepNote: false)
            busyKey = nil
        }
    }

    @discardableResult
    private func findServos(keepNote: Bool) async -> Bool {
        let result = await client.servoOp(["op": "find"], timeout: 45)
        guard result.ok else {
            numberingNoteOK = false
            numberingNote = L("找舵机失败：%@", String(describing: result.message))
            return false
        }
        let data = result.data?.objectValue
        let found = data?.list("found") ?? []
        numberingFound = found
        numberingMissing = data?.list("missing").compactMap(\.intValue) ?? []
        let servos = found.compactMap(\.objectValue).filter { ($0.text("kind") ?? "servo") == "servo" }
        let fresh = servos.first(where: { !$0.flag("known") }) ?? servos.first
        if !keepNote || numberingFrom.isEmpty || !servos.contains(where: { String($0.int("id") ?? -1) == numberingFrom }) {
            numberingFrom = fresh.flatMap { $0.int("id") }.map(String.init) ?? ""
        }
        if !keepNote || numberingTo.isEmpty || !numberingMissing.contains(Int(numberingTo) ?? -1) {
            numberingTo = numberingMissing.first.map(String.init) ?? ""
        }
        if !keepNote {
            numberingNote = nil
        }
        return true
    }

    private func askWriteID() {
        guard let from = Int(numberingFrom), let to = Int(numberingTo), from != to else { return }
        let target = numberingPositionName(to)
        pendingSetID = PendingSetID(
            from: from, to: to,
            ask: L("把 %@ 号改成 %@ 号（%@）？改的时候总线上只能有一颗 %@ 号；写 ID 会修改舵机 EEPROM，请先扶稳鸭子。", String(describing: from), String(describing: to), String(describing: target), String(describing: from))
        )
    }

    private func writeServoID(from: Int, to: Int) async {
        guard busyKey == nil else { return }
        busyKey = "numbering-write"
        numberingNote = nil
        Task {
            let result = await client.servoOp([
                "op": "set_id",
                "old": .number(Double(from)),
                "new": .number(Double(to))
            ], timeout: 15)
            guard result.ok else {
                busyKey = nil
                numberingNoteOK = false
                numberingNote = L("写 ID 失败：%@", String(describing: result.message))
                return
            }
            let wroteOK = result.data?.objectValue?.flag("ok") ?? false
            let refreshed = await findServos(keepNote: true)
            busyKey = nil
            if refreshed {
                let left = numberingMissing
                if wroteOK {
                    numberingNoteOK = true
                    numberingNote = L("这颗现在是 %@ 号（%@）。", String(describing: to), String(describing: numberingPositionName(to))) +
                        (left.isEmpty ? L("15 个位置都齐了。") : L("还差 %@ 颗（%@）：断电换下一颗，再点「找舵机」。", String(describing: left.count), String(describing: left.map(String.init).joined(separator: "、"))))
                } else {
                    numberingNoteOK = false
                    numberingNote = L("写了，但 %@ 号 ping 不通：再点一次「找舵机」看它现在是几号。", String(describing: to))
                }
            } else if wroteOK {
                numberingNoteOK = true
                numberingNote = L("已写入 %@ → %@（新 ID ping 得通），但重新扫描失败，请手动再点「找舵机」。", String(describing: from), String(describing: to))
            } else {
                numberingNoteOK = false
                numberingNote = L("写了，但 %@ 号 ping 不通：再点一次「找舵机」看它现在是几号。", String(describing: to))
            }
        }
    }

    private func officialButton(_ key: String, _ title: String, _ icon: String, _ tint: Color) -> some View {
        ActionButton(title: title, systemImage: icon, tint: tint, busy: busyKey == "official-\(key)",
                     disabled: busyKey != nil || !isOpen) {
            run("official-\(key)") {
                await client.servoOp([
                    "op": "official", "key": .string(key),
                    "seconds": 1.5, "mode": "profile", "acc": 100
                ], timeout: 30)
            }
        }
    }

    private var torqueCard: some View {
        StudioCard(L("扭矩与急停"), systemImage: "shield.lefthalf.filled") {
            HStack(spacing: 8) {
                ActionButton(title: L("全部扭矩开"), systemImage: "lock.open.fill", tint: .green,
                             busy: busyKey == "torqueOn", disabled: busyKey != nil || !isOpen) {
                    run("torqueOn") { await client.servoOp(["op": "torque", "on": 1], timeout: 20) }
                }
                ActionButton(title: L("全部卸力（急停）"), systemImage: "bolt.slash.fill", tint: .red, prominent: true,
                             busy: busyKey == "relax", disabled: busyKey != nil) {
                    guard busyKey == nil else { return }
                    busyKey = "relax"
                    Task {
                        let r = await client.relax()
                        busyKey = nil
                        client.notifyResult(r)
                    }
                }
            }
        }
    }

    private var poseCard: some View {
        StudioCard(L("保存的姿态"), systemImage: "bookmark.fill") {
            if poses.isEmpty {
                Text(L("暂无保存的姿态")).foregroundStyle(.secondary)
            } else {
                ForEach(Array(poses.enumerated()), id: \.offset) { _, value in
                    let p = value.objectValue ?? [:]
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.text("name") ?? L("未命名")).font(.subheadline.weight(.medium))
                            if let time = p.text("time") {
                                Text(time).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let file = p.text("file") {
                            Button(L("过去")) {
                                run("go-\(file)") {
                                    await client.servoOp(["op": "go_pose", "file": .string(file),
                                                          "seconds": 1.5, "mode": "profile", "acc": 100], timeout: 30)
                                }
                            }
                            .buttonStyle(SoftActionButtonStyle(tint: .blue))
                            .disabled(busyKey != nil || !isOpen)
                            Button(role: .destructive) {
                                run("delete-\(file)") {
                                    let r = await client.servoOp(["op": "delete_pose", "file": .string(file)], timeout: 15)
                                    if r.ok { await refreshPoses() }
                                    return r
                                }
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(SoftActionButtonStyle(tint: .red))
                            .disabled(busyKey != nil || !isOpen)
                        }
                    }
                    Divider()
                }
            }
            HStack(spacing: 8) {
                TextField(L("姿态名字，例如 缩起来"), text: $saveName)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                Button(L("存当前位置")) {
                    let name = saveName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    run("savePose") {
                        let r = await client.servoOp(["op": "save_pose", "name": .string(name)], timeout: 20)
                        if r.ok {
                            saveName = ""
                            await refreshPoses()
                        }
                        return r
                    }
                }
                .buttonStyle(SoftActionButtonStyle(tint: .green))
                .disabled(busyKey != nil || !isOpen || saveName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Button(L("刷新姿态列表")) { Task { await refreshPoses() } }
                .font(.caption.weight(.semibold))
                .disabled(busyKey != nil || !isOpen)
        }
    }

    private var rowsCard: some View {
        StudioCard(L("15 颗舵机"), systemImage: "list.number") {
            if let snap, !snap.rows.isEmpty {
                ForEach(snap.groupRows, id: \.0) { group, rows in
                    Text(group).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    ForEach(rows) { row in
                        ServoRowCard(row: row, enabled: isOpen && busyKey == nil) { id, pos in
                            run("goal-\(id)") {
                                await client.servoOp(["op": "goal", "id": .number(Double(id)), "pos": .number(Double(pos))], timeout: 15)
                            }
                        }
                        Divider()
                    }
                }
            } else {
                EmptyHint(text: L("接管总线或等主程序上报后会显示每颗舵机的位置、电压、温度与扭矩。"), systemImage: "slider.horizontal.3")
            }
        }
    }

    private func openServos() async {
        guard busyKey == nil else { return }
        busyKey = "open"
        openError = nil
        let result = await client.servoOpen()
        busyKey = nil
        if result.ok {
            client.notify(L("舵机总线已打开"))
            await refreshPoses()
        } else {
            openError = result.message
            client.notify(L("打开舵机总线未完成：%@", String(describing: result.message)))
        }
    }

    private func refreshPoses() async {
        let result = await client.servoOp(["op": "poses"], timeout: 10)
        if result.ok, let list = result.data?["poses"]?.arrayValue {
            poses = list
        }
    }

    private func run(_ key: String, _ work: @escaping () async -> CommandResult) {
        guard busyKey == nil else { return }
        busyKey = key
        Task {
            let result = await work()
            busyKey = nil
            client.notifyResult(result)
        }
    }
}

private struct ServoRowCard: View {
    let row: ServoRow
    let enabled: Bool
    let onGoal: (Int, Int) -> Void
    @State private var target: Double

    init(row: ServoRow, enabled: Bool, onGoal: @escaping (Int, Int) -> Void) {
        self.row = row
        self.enabled = enabled
        self.onGoal = onGoal
        _target = State(initialValue: Double(row.rawPosition ?? 2048))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(row.id)").font(.system(.caption, design: .monospaced).weight(.bold))
                    .frame(width: 26, alignment: .leading)
                Text(row.nameCN).font(.subheadline.weight(.medium))
                Spacer()
                if let torque = row.torque {
                    Pill(text: torque ? L("扭矩开") : L("卸力"), color: torque ? .green : .orange)
                }
                if !row.fresh { Pill(text: L("未更新"), color: .red) }
            }
            HStack(spacing: 10) {
                metric(L("原始"), row.rawPosition.map(String.init) ?? "—")
                metric(L("角度"), row.deg.map { Format.fixed($0, 1, unit: "°") } ?? "—")
                metric(L("电压"), row.volts.map { Format.fixed($0, 2, unit: "V") } ?? "—")
                metric(L("温度"), row.temp.map { Format.fixed($0, 0, unit: "°C") } ?? "—")
            }
            if let status = row.status, !status.isEmpty {
                Text(status).font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Slider(value: $target, in: 0...4095, step: 1)
                    .disabled(!enabled)
                Text("\(Int(target))").font(.system(.caption, design: .monospaced)).frame(width: 40, alignment: .trailing)
                Button(L("设到此")) { onGoal(row.id, Int(target)) }
                    .buttonStyle(SoftActionButtonStyle(tint: .blue))
                    .disabled(!enabled)
            }
            .font(.caption)
        }
        .padding(.vertical, 6)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(value).font(.system(.caption, design: .monospaced))
        }
    }
}
