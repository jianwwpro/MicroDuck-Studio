import SwiftUI

/// 传感器页：摄像头状态与 ToF 8×8 深度网格、开关（/api/camera、/api/tof、/api/sensors/power）。
/// 说明：摄像头实时画面走官方 WebRTC `/media-ws`，本 iOS 版本未实现（partial），仅展示后端健康状态与原始 JSON。
struct SensorsView: View {
    @EnvironmentObject var client: StudioClient
    @State private var camera: [String: JSONValue]?
    @State private var tof: [String: JSONValue]?
    @State private var loading = false
    @State private var error: String?
    @State private var message: String?
    @State private var messageOK = true
    @State private var busyKey: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                powerCard
                cameraCard
                tofCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await load() }
        .task {
            await load()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { break }
                await load(silent: true)
            }
        }
    }

    // MARK: - 开关

    private var powerCard: some View {
        StudioCard(L("传感器电源"), systemImage: "switch.2", trailing: AnyView(
            Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                .disabled(loading)
        )) {
            if let error { InlineMessage(text: error) }
            if let message { Banner(kind: messageOK ? .ok : .error, text: message) }
            powerRow(kind: "camera", label: L("摄像头"), data: camera)
            Divider()
            powerRow(kind: "tof", label: L("ToF 测距"), data: tof)
        }
    }

    private func powerRow(kind: String, label: String, data: [String: JSONValue]?) -> some View {
        let power = data?.text("power") ?? "—"
        let isOn = power == "on"
        return HStack(spacing: 8) {
            Text(label).font(.subheadline.weight(.semibold))
            Spacer()
            ActionButton(title: isOn ? L("关闭") : L("开启"), systemImage: isOn ? "power" : "power.circle",
                         tint: isOn ? .orange : .green, busy: busyKey == "power-\(kind)",
                         disabled: busyKey != nil) {
                setPower(kind: kind, on: !isOn)
            }
            .frame(width: 96)
        }
    }

    // MARK: - 摄像头

    private var cameraCard: some View {
        StudioCard(L("摄像头状态"), systemImage: "camera.fill", trailing: AnyView(
            Pill(text: stateLabel(camera?.text("state")), color: stateColor(camera?.text("state")))
        )) {
            if let cam = camera {
                if cam.text("power") == "off" {
                    EmptyHint(text: L("摄像头已关闭（power = off）"), systemImage: "camera.fill")
                } else if cam.text("power") == "absent" {
                    EmptyHint(text: L("后端未发现摄像头服务（power = absent）"), systemImage: "camera.badge.ellipsis")
                } else {
                    if let source = cam.text("source") { InfoRow(label: L("来源"), value: source, systemImage: "video") }
                    if let connected = cam["connected"]?.boolValue { InfoRow(label: L("服务连接"), value: connected ? L("已连接") : L("未连接"), systemImage: "link") }
                    if let state = cam.text("state") { InfoRow(label: L("状态"), value: state, systemImage: "waveform") }
                    if let reason = cam.text("reason"), !reason.isEmpty { InlineMessage(text: reason, isError: false) }
                    if let ago = cam.num("age_ms") { InfoRow(label: L("状态年龄"), value: Format.ms(ago), systemImage: "clock") }
                    if let auto = cam["auto"]?.objectValue, !auto.isEmpty {
                        JSONFieldsView(object: auto, title: L("自动曝光 / 服务管理"))
                    }
                }
                RawJSONDisclosure(title: L("camera 原始 JSON"), value: .object(cam))
            }
        }
    }

    // MARK: - ToF

    private var tofCard: some View {
        StudioCard(L("ToF 8×8 深度网格"), systemImage: "square.grid.3x3.fill", trailing: AnyView(
            Pill(text: stateLabel(tof?.text("state")), color: stateColor(tof?.text("state")))
        )) {
            if let t = tof {
                if t.text("power") == "off" {
                    EmptyHint(text: L("ToF 已关闭（power = off）"), systemImage: "square.grid.3x3")
                } else if t.text("power") == "absent" {
                    EmptyHint(text: L("后端未发现 ToF 服务（power = absent）"), systemImage: "square.grid.3x3")
                } else {
                    tofBody(t)
                }
                RawJSONDisclosure(title: L("ToF 原始 JSON"), value: .object(t))
            }
        }
    }

    @ViewBuilder
    private func tofBody(_ t: [String: JSONValue]) -> some View {
        let state = t.text("state") ?? "—"
        let validCount = t.int("valid_count") ?? 0
        InfoRow(label: L("状态"), value: state, systemImage: "sensor.tag.radiowaves.forward")
        if let sensor = t.text("sensor") { InfoRow(label: L("传感器"), value: sensor + (t.flag("simulated") ? L("（模拟）") : ""), systemImage: "cpu") }
        if let hz = t.num("hz") { InfoRow(label: L("频率"), value: Format.fixed(hz, 1, unit: " Hz"), systemImage: "waveform.path") }
        if let seq = t.int("seq") { InfoRow(label: L("帧序号"), value: "\(seq)", systemImage: "number") }
        if let age = t.num("age_ms") { InfoRow(label: L("数据年龄"), value: String(format: "%.0f ms", age), systemImage: "clock") }
        InfoRow(label: L("有效测距点"), value: "\(validCount) / 64", systemImage: "checkmark.circle")
        if let near = t.int("nearest_mm") { InfoRow(label: L("最近"), value: "\(near) mm", systemImage: "arrow.down.to.line") }
        if let far = t.int("farthest_mm") { InfoRow(label: L("最远"), value: "\(far) mm", systemImage: "arrow.up.to.line") }
        if let reason = t.text("reason"), !reason.isEmpty {
            InlineMessage(text: reason, isError: state == "error")
        }
        if state == "ready", let grid = tofGrid(t) {
            tofGridView(grid)
        } else if state != "ready" {
            EmptyHint(text: L("ToF 当前不可用：%@", String(describing: state)), systemImage: "sensor.tag.radiowaves.forward")
        }
        if t.flag("simulated") {
            Banner(kind: .info, text: L("当前 ToF 为模拟数据，不代表真实测距。"))
        }
    }

    private struct TofCell: Identifiable {
        let id: Int
        let kind: String
        let mm: Int?
        let status: Int
    }

    private func tofGrid(_ t: [String: JSONValue]) -> [TofCell]? {
        if let zones = t["zones"]?.arrayValue, zones.count == 64 {
            return zones.enumerated().map { index, value in
                let o = value.objectValue ?? [:]
                return TofCell(id: index, kind: o.text("kind") ?? "unusable", mm: o.int("mm"), status: o.int("status") ?? -1)
            }
        }
        let distances = t.list("distance_mm").compactMap(\.intValue)
        let statuses = t.list("status").compactMap(\.intValue)
        guard distances.count == 64, statuses.count == 64 else { return nil }
        return (0..<64).map { index in
            let mm = distances[index]
            let st = statuses[index]
            let kind: String
            if st == 255 { kind = "no_target" }
            else if (st == 5 || st == 9), mm > 0 { kind = "range" }
            else { kind = "unusable" }
            return TofCell(id: index, kind: kind, mm: kind == "range" ? mm : nil, status: st)
        }
    }

    private func tofGridView(_ cells: [TofCell]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 8)
        return VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(cells) { cell in
                    Text(cell.mm.map(String.init) ?? (cell.kind == "no_target" ? "—" : "×"))
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(cellTextColor(cell))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(cellBackground(cell), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .accessibilityLabel(L("第 %@ 行第 %@ 列，%@", String(describing: cell.id / 8 + 1), String(describing: cell.id % 8 + 1), String(describing: cell.mm.map { L("%@ 毫米", String(describing: $0)) } ?? L("无数据"))))
                }
            }
            HStack(spacing: 10) {
                legend(color: .green.opacity(0.35), text: L("近 < 800mm"))
                legend(color: .blue.opacity(0.30), text: L("中"))
                legend(color: .orange.opacity(0.30), text: L("远"))
                legend(color: Color(.tertiarySystemFill), text: L("无效 / 无目标"))
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func cellBackground(_ cell: TofCell) -> Color {
        guard let mm = cell.mm else { return Color(.tertiarySystemFill) }
        if mm < 800 { return .green.opacity(0.35) }
        if mm < 2000 { return .blue.opacity(0.30) }
        return .orange.opacity(0.30)
    }

    private func cellTextColor(_ cell: TofCell) -> Color {
        cell.mm == nil ? .secondary : .primary
    }

    private func legend(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            Text(text)
        }
    }

    // MARK: - 数据

    private func stateLabel(_ state: String?) -> String {
        switch state {
        case "ready": return L("就绪")
        case "waiting": return L("等待数据")
        case "unavailable": return L("不可用")
        case "error": return L("出错")
        case "off": return L("已关闭")
        case "absent": return L("未找到服务")
        default: return state ?? L("未读到")
        }
    }

    private func stateColor(_ state: String?) -> Color {
        switch state {
        case "ready": return .green
        case "waiting": return .orange
        case "error": return .red
        case "unavailable", "off", "absent": return .secondary
        default: return .secondary
        }
    }

    private func powerText(_ power: String) -> String {
        switch power {
        case "on": return L("已开启")
        case "off": return L("已关闭")
        case "absent": return L("未找到服务")
        default: return power
        }
    }

    private func load(silent: Bool = false) async {
        if loading { return }
        loading = true
        if !silent { error = nil }
        let c = await client.get("/api/camera", timeout: 8)
        let t = await client.get("/api/tof", timeout: 8)
        loading = false
        var errs: [String] = []
        if c.ok, let data = c.json["data"]?.objectValue { camera = data }
        else if let e = c.error, camera == nil { errs.append(L("摄像头：%@", String(describing: e))) }
        if t.ok, let data = t.json["data"]?.objectValue { tof = data }
        else if let e = t.error, tof == nil { errs.append("ToF：\(e)") }
        error = errs.isEmpty ? nil : errs.joined(separator: "；")
    }

    private func setPower(kind: String, on: Bool) {
        guard busyKey == nil else { return }
        busyKey = "power-\(kind)"
        message = nil
        Task {
            let resp = await client.post("/api/sensors/power", body: [
                "kind": .string(kind), "on": .bool(on)
            ], timeout: 20)
            busyKey = nil
            if resp.ok {
                messageOK = true
                message = L("%@已%@", String(describing: kind == "camera" ? L("摄像头") : "ToF"), String(describing: on ? L("开启") : L("关闭")))
                await load(silent: true)
            } else {
                messageOK = false
                message = L("开关没成：%@", String(describing: resp.error ?? L("后端拒绝")))
            }
        }
    }
}
