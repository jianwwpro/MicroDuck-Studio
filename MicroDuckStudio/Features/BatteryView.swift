import SwiftUI

/// 电池页：显示官方电量估算结果（state.battery），并通过 WebSocket `battery.op`
/// 读取 / 保存电量估算设置（get / set / calibrate）。只警告，不会让鸭子自动动作。
struct BatteryView: View {
    @EnvironmentObject var client: StudioClient
    @State private var data: [String: JSONValue]?
    @State private var loading = false
    @State private var loadError: String?
    @State private var busyKey: String?
    @State private var message: String?
    @State private var messageOK = true

    @State private var preset = "2s_liion"
    @State private var warnPct = "30"
    @State private var redPct = "15"
    @State private var loadFloor = "6.9"
    @State private var calOffset = "0"
    @State private var meter = ""
    @State private var calibration: [String: JSONValue]?
    @State private var calError: String?
    @State private var rawArgs = "{\n  \"op\": \"get\"\n}"

    private let defaultPresets: [String: String] = [
        "2s_liion": L("2S 锂电（NP-F550 等）"),
        "bench": L("台架电源（不算电量）")
    ]
    private let defaultSettings: [String: JSONValue] = [
        "preset": .string("2s_liion"), "warn_pct": .number(30), "red_pct": .number(15),
        "load_floor_v": .number(6.9), "cal_offset_v": .number(0.0)
    ]

    private var presets: [String: String] {
        let raw = data?.dict("presets") ?? [:]
        if raw.isEmpty { return defaultPresets }
        return raw.compactMapValues(\.stringValue)
    }

    private var defaults: [String: JSONValue] {
        let raw = data?.dict("defaults") ?? [:]
        return raw.isEmpty ? defaultSettings : raw
    }

    private var ranges: [String: [Double]] {
        let raw = data?.dict("ranges") ?? [:]
        var out: [String: [Double]] = [
            "warn_pct": [15, 60], "red_pct": [5, 40],
            "load_floor_v": [6.6, 7.4], "cal_offset_v": [-0.5, 0.5]
        ]
        for (k, v) in raw {
            let arr = v.arrayValue?.compactMap(\.doubleValue) ?? []
            if arr.count >= 2 { out[k] = [arr[0], arr[1]] }
        }
        return out
    }

    private var bench: Bool { preset == "bench" }
    private var settingsDirty: Bool {
        guard let saved = data?.dict("settings"), !saved.isEmpty else { return false }
        let savedPreset = saved.text("preset") ?? "2s_liion"
        let savedWarn = saved.int("warn_pct") ?? 30
        let savedRed = saved.int("red_pct") ?? 15
        let savedFloor = saved.num("load_floor_v") ?? 6.9
        let savedOffset = saved.num("cal_offset_v") ?? 0
        return preset != savedPreset
            || Double(warnPct.trimmingCharacters(in: .whitespaces)) != Double(savedWarn)
            || Double(redPct.trimmingCharacters(in: .whitespaces)) != Double(savedRed)
            || Double(loadFloor.trimmingCharacters(in: .whitespaces)) != savedFloor
            || Double(calOffset.trimmingCharacters(in: .whitespaces)) != savedOffset
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .warn, text: L("电池只提醒，不会让鸭子自己停"))
                currentCard
                settingsCard
                calibrationCard
                RawCommandCard(title: L("电池原始指令（battery.op）"),
                               hint: L("WebSocket 指令：{op:\"get\"}、{op:\"set\", values:{...}}、{op:\"calibrate\", measured_v:7.62}。设置只存在 Studio 里，不碰鸭子。"),
                               buttonTitle: L("发送 battery.op"), text: $rawArgs) { json in
                    let r = await client.cmd("battery.op", json.objectValue ?? [:], timeout: 10)
                    if r.ok, let obj = r.data?.objectValue {
                        await MainActor.run {
                            data = obj
                            applySettings(obj)
                        }
                    }
                    return r
                }
                RawJSONDisclosure(title: L("电池设置原始数据"), value: data.map { .object($0) })
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await load() }
        .task { await load() }
        .onChange(of: client.connection) { _, newValue in
            if newValue == .open { Task { await load() } }
        }
    }

    // MARK: - 当前电量

    private var currentCard: some View {
        let b = client.state?.battery ?? [:]
        let mode = b.text("mode")
        let pct = b.int("pct") ?? b.num("pct").map { Int($0.rounded()) }
        let volts = b.num("volts")
        var headline: String {
            if b.isEmpty { return L("等待主程序上报电量…") }
            switch mode {
            case "no_data": return L("现在读不到舵机电压")
            case "estimating":
                let left = b.int("estimating_left_s").map { L("，约 %@ 秒后出数", String(describing: $0)) } ?? ""
                return L("估算中%@", String(describing: left))
            case "bench":
                return volts.map { String(format: L("%.2f V（台架电源）"), $0) } ?? L("台架电源")
            case "calm", "load_rough":
                var parts: [String] = []
                if let pct { parts.append(L("电量约 %@%", String(describing: pct))) }
                if let volts { parts.append(String(format: "%.2f V", volts)) }
                return parts.isEmpty ? "—" : parts.joined(separator: " · ")
            default:
                return volts.map { String(format: "%.2f V", $0) } ?? "—"
            }
        }
        let color: Color = {
            if b.flag("red") || b.flag("low_volt") { return .red }
            if b.flag("warn") { return .orange }
            return .green
        }()
        return StudioCard(L("当前电量"), systemImage: "battery.75percent", trailing: AnyView(
            Pill(text: b.isEmpty ? L("无数据") : (mode == "bench" ? L("台架") : (pct.map { "\($0)%" } ?? "—")), color: color)
        )) {
            Text(headline).font(.title3.weight(.semibold)).foregroundStyle(.primary)
            if b.flag("low_volt") {
                Banner(kind: .error, text: L("供电电压已低于负载电压线"))
            }
            if b.flag("warn") { Banner(kind: .warn, text: L("电量已到提醒线")) }
            if b.flag("red") { Banner(kind: .error, text: L("电量已到红线")) }
            if let spread = b["spread"]?.objectValue, !spread.isEmpty {
                JSONFieldsView(object: spread, title: L("15 颗舵机电压分布"))
            }
            if b.isEmpty {
                Text(L("暂无电量数据")).foregroundStyle(.secondary)
            } else {
                RawJSONDisclosure(title: L("state.battery 原始数据"), value: .object(b))
            }
        }
    }

    // MARK: - 设置

    private var settingsCard: some View {
        StudioCard(L("电量提醒设置"), systemImage: "slider.horizontal.3", trailing: AnyView(
            Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                .disabled(loading || busyKey != nil)
        )) {
            if loading && data == nil { CenteredProgress(text: L("正在读取电池设置…")) }
            if let loadError { InlineMessage(text: loadError) }
            if let message { Banner(kind: messageOK ? .ok : .error, text: message) }
            if data == nil && !loading {
                Text(L("等待电池设置…")).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("电池型号")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Picker(L("电池型号"), selection: $preset) {
                        ForEach(presets.keys.sorted(), id: \.self) { key in
                            Text(presets[key] ?? key).tag(key)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(busyKey != nil)
                }
                if !bench {
                    numberField(title: L("提醒线（黄）"), text: $warnPct, unit: "%", range: ranges["warn_pct"] ?? [15, 60],
                                note: L("默认 %@%，范围 15–60%。", String(describing: defaults.int("warn_pct") ?? 30)))
                    numberField(title: L("红线"), text: $redPct, unit: "%", range: ranges["red_pct"] ?? [5, 40],
                                note: L("默认 %@%，至少比提醒线低 5%。", String(describing: defaults.int("red_pct") ?? 15)))
                }
                numberField(title: L("负载电压线"), text: $loadFloor, unit: "V", range: ranges["load_floor_v"] ?? [6.6, 7.4],
                            note: L("默认 %@ V；连续 30 秒低于它出最醒目提醒。", String(describing: Format.number(defaults.num("load_floor_v") ?? 6.9, digits: 2))))
                numberField(title: L("读数校准"), text: $calOffset, unit: "V", range: ranges["cal_offset_v"] ?? [-0.5, 0.5],
                            note: L("电池端实测电压 − 舵机读数，默认 0，范围 -0.5–0.5 V。"))
                if let error = validationError {
                    InlineMessage(text: error, isError: true)
                }
                HStack(spacing: 8) {
                    ActionButton(title: L("保存设置"), systemImage: "square.and.arrow.down.fill", tint: .blue,
                                 prominent: true, busy: busyKey == "save", disabled: busyKey != nil || !settingsDirty || validationError != nil) {
                        Task { await save() }
                    }
                    ActionButton(title: L("填入默认值"), systemImage: "arrow.counterclockwise", tint: .orange,
                                 busy: busyKey == "reset", disabled: busyKey != nil || data == nil) {
                        Task { await resetDefaults() }
                    }
                }
            }
        }
    }

    private func numberField(title: String, text: Binding<String>, unit: String, range: [Double], note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title).font(.subheadline)
                Spacer()
                TextField(L("值"), text: text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.system(.subheadline, design: .monospaced))
                    .padding(.horizontal, 10)
                    .frame(width: 100, height: 38)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .disabled(busyKey != nil)
                Text(unit).font(.footnote).foregroundStyle(.secondary).frame(width: 22, alignment: .leading)
            }
        }
        .padding(.vertical, 3)
    }

    private var validationError: String? {
        guard let warn = Int(warnPct.trimmingCharacters(in: .whitespaces)), let red = Int(redPct.trimmingCharacters(in: .whitespaces)) else {
            return L("提醒线和红线要填整数。")
        }
        guard let floor = Double(loadFloor.trimmingCharacters(in: .whitespaces)),
              let offset = Double(calOffset.trimmingCharacters(in: .whitespaces)) else {
            return L("负载电压线和读数校准要填数字。")
        }
        if !bench {
            if !(15...60).contains(warn) { return L("提醒线要在 15–60% 之间。") }
            if !(5...40).contains(red) { return L("红线要在 5–40% 之间。") }
            if red > warn - 5 { return L("红线（%@%）要比提醒线（%@%）至少低 5%。", String(describing: red), String(describing: warn)) }
        }
        if !(6.6...7.4).contains(floor) { return L("负载电压线要在 6.6–7.4 V 之间。") }
        if !(-0.5...0.5).contains(offset) { return L("读数校准要在 -0.5–0.5 V 之间。") }
        return nil
    }

    // MARK: - 校准

    private var calibrationCard: some View {
        StudioCard(L("我量了电池电压"), systemImage: "ruler.fill") {
            HStack(spacing: 8) {
                TextField(L("例如 7.62"), text: $meter)
                    .keyboardType(.decimalPad)
                    .font(.system(.subheadline, design: .monospaced))
                    .padding(.horizontal, 12)
                    .frame(height: 42)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .disabled(busyKey != nil)
                Text("V").font(.caption).foregroundStyle(.secondary)
                ActionButton(title: L("算一下"), systemImage: "function", tint: .blue,
                             busy: busyKey == "calibrate", disabled: busyKey != nil || paramMeter == nil) {
                    Task { await calibrate() }
                }
                .frame(width: 112)
            }
            if let calError { InlineMessage(text: calError) }
            if let cal = calibration {
                let ok = cal.flag("ok")
                let offset = cal.num("offset")
                let reason = cal.text("reason") ?? (ok ? L("计算完成") : L("无法校准"))
                let confirm = cal.flag("confirm")
                if ok, let offset {
                    Banner(kind: confirm ? .warn : .info, text: reason,
                           detail: L("建议校准值：%@ V", String(describing: String(format: "%+.2f", offset))) + (confirm ? L("。差值较大，请确认是在 HAT 电池输入端测量的。") : ""))
                    if let servoV = cal.num("servo_v") {
                        InfoRow(label: L("舵机读数"), value: String(format: "%.3f V", servoV), systemImage: "bolt")
                    }
                    ActionButton(title: L("%@这个校准（%@ V）", String(describing: confirm ? L("确认并使用") : L("使用")), String(describing: String(format: "%+.2f", offset))),
                                 systemImage: "checkmark.circle.fill", tint: .green, prominent: true,
                                 busy: busyKey == "apply-cal", disabled: busyKey != nil) {
                        Task { await saveCalibration(offset: offset) }
                    }
                } else {
                    InlineMessage(text: reason, isError: true)
                }
            }
        }
    }

    private var paramMeter: Double? {
        guard let v = Double(meter.trimmingCharacters(in: .whitespaces)), (6.0...9.0).contains(v) else { return nil }
        return v
    }

    // MARK: - 操作

    private func load() async {
        guard !loading else { return }
        loading = true
        loadError = nil
        defer { loading = false }
        let r = await client.cmd("battery.op", ["op": "get"], timeout: 8)
        if r.ok, let obj = r.data?.objectValue {
            data = obj
            applySettings(obj)
        } else if data == nil {
            loadError = r.message
        }
    }

    private func applySettings(_ obj: [String: JSONValue]) {
        let s = obj.dict("settings")
        let d = obj.dict("defaults").isEmpty ? defaultSettings : obj.dict("defaults")
        preset = s.text("preset") ?? d.text("preset") ?? "2s_liion"
        warnPct = String(s.int("warn_pct") ?? d.int("warn_pct") ?? 30)
        redPct = String(s.int("red_pct") ?? d.int("red_pct") ?? 15)
        loadFloor = String(format: "%.1f", s.num("load_floor_v") ?? d.num("load_floor_v") ?? 6.9)
        calOffset = String(format: "%.2f", s.num("cal_offset_v") ?? d.num("cal_offset_v") ?? 0)
    }

    private func save() async {
        guard busyKey == nil, validationError == nil else { return }
        let warn = Int(warnPct.trimmingCharacters(in: .whitespaces)) ?? 30
        let red = Int(redPct.trimmingCharacters(in: .whitespaces)) ?? 15
        let floor = Double(loadFloor.trimmingCharacters(in: .whitespaces)) ?? 6.9
        let offset = Double(calOffset.trimmingCharacters(in: .whitespaces)) ?? 0
        let values: [String: JSONValue] = [
            "preset": .string(preset),
            "warn_pct": .number(Double(warn)),
            "red_pct": .number(Double(red)),
            "load_floor_v": .number(floor),
            "cal_offset_v": .number(offset)
        ]
        await sendSet(values, success: L("电池设置已保存，马上生效"))
    }

    private func saveCalibration(offset: Double) async {
        guard busyKey == nil else { return }
        busyKey = "apply-cal"
        Task { await sendSet(["cal_offset_v": .number(offset)], success: L("已应用读数校准")) }
    }

    private func resetDefaults() async {
        guard busyKey == nil else { return }
        busyKey = "reset"
        message = nil
        let d = defaults
        let values: [String: JSONValue] = [
            "preset": d["preset"] ?? .string("2s_liion"),
            "warn_pct": d["warn_pct"] ?? .number(30),
            "red_pct": d["red_pct"] ?? .number(15),
            "load_floor_v": d["load_floor_v"] ?? .number(6.9),
            "cal_offset_v": d["cal_offset_v"] ?? .number(0.0)
        ]
        let r = await client.cmd("battery.op", ["op": "set", "values": .object(values)], timeout: 10)
        busyKey = nil
        if r.ok, let obj = r.data?.objectValue {
            data = obj
            applySettings(obj)
            messageOK = true
            message = L("已恢复默认电池设置")
        } else {
            messageOK = false
            message = L("恢复默认没成：%@", String(describing: r.message))
        }
    }

    private func sendSet(_ values: [String: JSONValue], success: String) async {
        if busyKey == nil { busyKey = "save" }
        message = nil
        let raws = values
        let r = await client.cmd("battery.op", ["op": "set", "values": .object(raws)], timeout: 10)
        busyKey = nil
        if r.ok, let obj = r.data?.objectValue {
            data = obj
            applySettings(obj)
            messageOK = true
            message = success
            calibration = nil
            calError = nil
            client.notify(success)
        } else {
            messageOK = false
            message = L("没存成：%@", String(describing: r.message))
        }
    }

    private func calibrate() async {
        guard busyKey == nil, let measured = paramMeter else { return }
        busyKey = "calibrate"
        calibration = nil
        calError = nil
        message = nil
        let r = await client.cmd("battery.op", ["op": "calibrate", "measured_v": .number(measured)], timeout: 10)
        busyKey = nil
        if r.ok {
            if let obj = r.data?.objectValue {
                calibration = obj
            } else {
                calibrateErrorFallback(L("后端没有返回校准结果"))
            }
        } else {
            calibrateErrorFallback(r.message)
        }
    }

    private func calibrateErrorFallback(_ text: String) {
        calibration = ["ok": .bool(false), "reason": .string(text)]
    }
}
