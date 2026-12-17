import SwiftUI

/// IMU 页：实时读数、hold、验证并保存方向、重做会话、粗校采数、选择 IMU 类型与原始 imu.op。
/// 说明：完整的多步自动 solve 采集流程在本版本中仅提供后端已有指令入口（partial）。
struct ImuView: View {
    @EnvironmentObject var client: StudioClient
    @State private var busyKey: String?
    @State private var error: String?
    @State private var rawArgs = "{\n  \"op\": \"hold\"\n}"

    private var imu: IMUSnapshot? { client.imu }
    private var mountQuat: [Double] { imu?.mount["quat"]?.arrayValue?.compactMap(\.doubleValue) ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .info, text: "IMU 安装方向：验证前先摆正鸭子并保持静止")
                liveCard
                mountCard
                verifyCard
                redoCard
                coarseCard
                profileCard
                RawCommandCard(title: "IMU 原始指令（imu.op）",
                               hint: "完整 solve 需要按后端 imu_calib 规则准备 samples，并携带 basis_mount_wxyz 等字段；这里保留与官方 WebSocket 一致的原始 JSON 入口。",
                               buttonTitle: "发送 imu.op", text: $rawArgs) { json in
                    await client.cmd("imu.op", json.objectValue ?? [:], timeout: 70)
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await refresh() }
    }

    // MARK: - 实时读数

    private var liveCard: some View {
        StudioCard("实时姿态", systemImage: "gyroscope", trailing: AnyView(
            Pill(text: imu?.ready == true ? "就绪" : (imu?.mode ?? "未读到"),
                 color: imu?.ready == true ? .green : .orange,
                 systemImage: imu?.ready == true ? "checkmark.circle.fill" : "clock")
        )) {
            if let imu {
                InfoRow(label: "模式 / 来源", value: "\(imu.mode ?? "—") · \(imu.source ?? "—")", systemImage: "cpu")
                InfoRow(label: "ready / valid", value: "\(boolText(imu.ready)) / \(boolText(imu.valid))", systemImage: "checkmark.shield")
                InfoRow(label: "读数年龄", value: imu.ageMs.map { Format.ms($0) } ?? "—", systemImage: "clock")
                InfoRow(label: "数值年龄", value: imu.valuesAgeMs.map { Format.ms($0) } ?? "—", systemImage: "clock.badge.exclamationmark")
                InfoRow(label: "温度", value: imu.temperature.map { Format.fixed($0, 1, unit: "°C") } ?? "—", systemImage: "thermometer.medium")
                if !imu.gravity.isEmpty {
                    InfoRow(label: "重力", value: imu.gravity.map { Format.fixed($0, 3) }.joined(separator: ", "), systemImage: "arrow.down.to.line", monospaced: true)
                }
                if !imu.accel.isEmpty {
                    InfoRow(label: "加速度 m/s²", value: imu.accel.map { Format.fixed($0, 3) }.joined(separator: ", "), systemImage: "waveform.path.ecg", monospaced: true)
                }
                if !imu.gyro.isEmpty {
                    InfoRow(label: "角速度 rad/s", value: imu.gyro.map { Format.fixed($0, 3) }.joined(separator: ", "), systemImage: "rotate.3d", monospaced: true)
                }
                if !imu.quaternion.isEmpty {
                    InfoRow(label: "四元数 wxyz", value: imu.quaternion.map { Format.fixed($0, 3) }.joined(separator: ", "), systemImage: "cube", monospaced: true)
                }
                if let pe = imu.profileError, !pe.isEmpty { InlineMessage(text: pe) }
                if let me = imu.metadataError, !me.isEmpty { InlineMessage(text: me) }
            } else {
                EmptyHint(text: client.connection.isOpen ? "等待 IMU 快照…" : "还没连上 Studio", systemImage: "gyroscope")
            }
            ActionButton(title: "读取 hold 指令", systemImage: "hand.raised.fill", tint: .blue,
                         busy: busyKey == "hold", disabled: busyKey != nil || !client.connection.isOpen) {
                run("hold") { await client.cmd("imu.op", ["op": "hold"], timeout: 20) }
            }
            if let err = error { InlineMessage(text: err) }
        }
    }

    // MARK: - 安装方向

    private var mountCard: some View {
        StudioCard("当前安装方向（mount）", systemImage: "cube.transparent") {
            if let imu {
                if let quat = imu.mount["quat"]?.arrayValue, !quat.isEmpty {
                    InfoRow(label: "quat wxyz", value: quat.compactMap(\.doubleValue).map { Format.fixed($0, 4) }.joined(separator: ", "),
                            systemImage: "cube", monospaced: true)
                } else {
                    Text("没有读到已保存的 mount.quat").font(.caption).foregroundStyle(.orange)
                }
                InfoRow(label: "已核对 verified", value: boolText(imu.mount["verified"]?.boolValue), systemImage: "checkmark.seal")
                if let cfg = imu.configuredProfile {
                    InfoRow(label: "已配置 IMU 类型", value: cfg, systemImage: "gearshape")
                }
                JSONFieldsView(object: imu.health, title: "health")
                if let detected = imu.detected.isEmpty ? nil : imu.detected {
                    JSONFieldsView(object: detected, title: "detected")
                }
                if let job = imu.job {
                    JSONFieldsView(object: job, title: "正在进行的 IMU 任务")
                }
                if let diagnostic = imu.diagnostic, !diagnostic.isNull {
                    RawJSONDisclosure(title: "diagnostic 原始数据", value: diagnostic)
                }
            } else {
                Text("等待 IMU 数据").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 验证

    private var verifyCard: some View {
        StudioCard("验证并保存方向", systemImage: "checkmark.shield.fill") {
            ActionButton(title: "确认扶稳，开始验证", systemImage: "checkmark.seal.fill", tint: .green, prominent: true,
                         busy: busyKey == "verify", disabled: busyKey != nil || mountQuat.count != 4 || !client.connection.isOpen) {
                run("verify") {
                    await client.cmd("imu.op", [
                        "op": "verify", "confirmed": true,
                        "mount_wxyz": .array(mountQuat.map { .number($0) })
                    ], timeout: 40)
                }
            }
            if mountQuat.count != 4 {
                Text("当前没有可用的 mount.quat，无法验证").font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    // MARK: - 重做初次校准

    private var redoCard: some View {
        StudioCard("初次 IMU 校准 / 重做会话", systemImage: "arrow.triangle.2.circlepath") {
            if let redo = imu?.redo, !redo.isNull {
                RawJSONDisclosure(title: "redo 状态", value: redo)
                if let obj = redo.objectValue {
                    InfoRow(label: "active", value: boolText(obj["active"]?.boolValue), systemImage: "flag")
                    if let can = obj["can_start"]?.boolValue {
                        InfoRow(label: "can_start", value: boolText(can), systemImage: "play.circle")
                    }
                    if let reason = obj.text("reason"), !reason.isEmpty {
                        Text(reason).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: 8) {
                ActionButton(title: "开始重做会话", systemImage: "play.fill", tint: .orange,
                             busy: busyKey == "redo-start", disabled: busyKey != nil) {
                    run("redo-start") {
                        await client.cmd("imu.op", ["op": "redo-start", "confirmed": true], timeout: 40)
                    }
                }
                ActionButton(title: "取消重做会话", systemImage: "xmark.circle.fill", tint: .red,
                             busy: busyKey == "redo-cancel", disabled: busyKey != nil) {
                    run("redo-cancel") {
                        await client.cmd("imu.op", ["op": "redo-cancel", "confirmed": true], timeout: 40)
                    }
                }
            }
        }
    }

    // MARK: - 粗校采数

    private var coarseCard: some View {
        StudioCard("粗校采数（静止 / 前倾 / 后仰）", systemImage: "waveform.badge.plus") {
            if let cs = imu?.raw["coarse_sampling"], !cs.isNull {
                RawJSONDisclosure(title: "coarse_sampling 状态", value: cs)
            }
            HStack(spacing: 8) {
                coarseButton("still", "静止 3 秒", .blue)
                coarseButton("fwd", "前倾 3 秒", .orange)
                coarseButton("back", "后仰 2 秒", .purple)
            }

        }
    }

    private func coarseButton(_ phase: String, _ title: String, _ tint: Color) -> some View {
        ActionButton(title: title, systemImage: "record.circle", tint: tint,
                     busy: busyKey == "capture-\(phase)", disabled: busyKey != nil) {
            run("capture-\(phase)") {
                await client.cmd("imu.op", ["op": "coarse-capture", "phase": .string(phase),
                                             "seconds": phase == "back" ? 2 : 3], timeout: 25)
            }
        }
    }

    // MARK: - 类型选择

    private var profileCard: some View {
        StudioCard("IMU 类型 / 安装方向导入", systemImage: "square.and.arrow.down") {
            if let ps = imu?.profileSelection, !ps.isNull {
                RawJSONDisclosure(title: "profile_selection 状态", value: ps)
            }
            HStack(spacing: 8) {
                profileButton("legacy", "选择 legacy")
                profileButton("qinmo", "选择 qinmo")
            }

        }
    }

    private func profileButton(_ profile: String, _ title: String) -> some View {
        ActionButton(title: title, systemImage: "cpu", tint: .indigo,
                     busy: busyKey == "profile-\(profile)", disabled: busyKey != nil) {
            run("profile-\(profile)") {
                await client.cmd("imu.op", ["op": "profile-select", "profile": .string(profile), "confirmed": true], timeout: 40)
            }
        }
    }

    // MARK: - Helpers

    private func boolText(_ v: Bool?) -> String {
        guard let v else { return "—" }
        return v ? "是" : "否"
    }

    private func refresh() async {
        _ = await client.refreshSession()
    }

    private func run(_ key: String, _ work: @escaping () async -> CommandResult) {
        guard busyKey == nil else { return }
        busyKey = key
        error = nil
        Task {
            let r = await work()
            busyKey = nil
            if !r.ok { error = r.message }
            client.notifyResult(r)
        }
    }
}
