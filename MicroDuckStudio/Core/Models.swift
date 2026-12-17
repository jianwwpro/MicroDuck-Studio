import Foundation
import SwiftUI

// MARK: - 基础响应

struct StudioSession {
    let csrf: String
    let duck: JSONValue?
    let version: String
}

struct APIResponse {
    let status: Int
    let json: JSONValue
    let transportError: String?

    var ok: Bool {
        if let flag = json["ok"]?.boolValue { return flag }
        return (200..<300).contains(status)
    }

    var error: String? {
        if let e = json["error"]?.stringValue, !e.isEmpty { return e }
        if let e = json["reason"]?.stringValue, !e.isEmpty { return e }
        if let transportError, !transportError.isEmpty { return transportError }
        if status == 0 { return L("连不上 Studio") }
        if !ok { return L("请求失败（HTTP %@）", String(describing: status)) }
        return nil
    }

    var data: JSONValue? { json["data"] }
}

struct CommandResult {
    let ok: Bool
    let reason: String?
    let error: String?
    let data: JSONValue?
    let raw: JSONValue

    var message: String {
        if let reason, !reason.isEmpty { return reason }
        if let error, !error.isEmpty { return error }
        if ok { return L("完成") }
        if let r = raw["reason"]?.stringValue { return r }
        return L("没有回执")
    }

    static func failure(_ message: String) -> CommandResult {
        CommandResult(ok: false, reason: nil, error: message, data: nil,
                      raw: .object(["ok": false, "error": .string(message)]))
    }
}

// MARK: - 姿态

enum Posture: String {
    case absent, starting, commissioning, sitting, limp, walking, policy, holding, homing, unknown
    case servoSession = "servo_session"

    init(raw: String?) {
        self = Posture(rawValue: raw ?? "") ?? .unknown
    }

    var label: String {
        switch self {
        case .absent: return L("主程序没在跑")
        case .starting: return L("启动中")
        case .commissioning: return L("标定模式")
        case .sitting: return L("坐着")
        case .limp: return L("已卸力")
        case .walking: return L("走路中")
        case .policy: return L("模型接管")
        case .holding: return L("保持站姿")
        case .homing: return L("正在回站姿")
        case .servoSession: return L("正在调舵机")
        case .unknown: return L("状态未知")
        }
    }

    var symbol: String {
        switch self {
        case .absent: return "wifi.slash"
        case .starting, .homing: return "arrow.triangle.2.circlepath"
        case .commissioning: return "wrench.and.screwdriver"
        case .sitting: return "chair.lounge"
        case .limp: return "bolt.slash"
        case .walking: return "figure.walk"
        case .policy: return "cpu"
        case .holding: return "figure.stand"
        case .servoSession: return "slider.horizontal.3"
        case .unknown: return "questionmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .absent, .limp, .unknown: return .red
        case .starting, .homing, .commissioning, .servoSession: return .orange
        case .walking, .policy, .holding, .sitting: return .green
        }
    }
}

// MARK: - 状态（/ws state）

struct TodoItem: Identifiable {
    let id: String
    let level: String
    let msg: String
    let hint: String
    var isError: Bool { level == "error" }
    var isWarn: Bool { level == "warn" }
}

struct OnboardingRow: Identifiable {
    let id: String
    let title: String
    let state: String
    let text: String
    let note: String?
    let marked: String?
    let actions: [[String: JSONValue]]
    let mark: [String: JSONValue]

    func ask(_ kind: String) -> String? {
        mark[kind]?["ask"]?.stringValue
    }

    var stateLabel: String {
        switch state {
        case "ok": return marked == "skip" ? L("已跳过") : (marked == "done" ? L("已完成") : L("完成"))
        case "todo": return L("待办")
        case "no": return L("未完成")
        case "unk": return L("未知")
        default: return state
        }
    }
    var stateSymbol: String {
        switch state {
        case "ok": return marked == "skip" ? "arrow.uturn.forward.circle.fill" : "checkmark.circle.fill"
        case "todo": return "circle"
        case "no": return "xmark.circle.fill"
        default: return "questionmark.circle.fill"
        }
    }
    var tint: Color {
        switch state {
        case "ok": return marked == "skip" ? .orange : .green
        case "no": return .red
        case "todo": return .secondary
        default: return .orange
        }
    }
}

struct OnboardingView {
    let raw: [String: JSONValue]
    var header: [String: JSONValue] { raw.dict("header") }
    var headerText: String { header.str("text") }
    var headerOK: Bool { header.flag("ok") }
    var rows: [OnboardingRow] {
        raw.list("rows").compactMap { value in
            guard let row = value.objectValue else { return nil }
            let key = row.text("key") ?? UUID().uuidString
            return OnboardingRow(
                id: key,
                title: row.text("title") ?? row.text("label") ?? key,
                state: row.text("state") ?? "unk",
                text: row.text("text") ?? "",
                note: row.text("note"),
                marked: row.text("marked"),
                actions: row.list("actions").compactMap { $0.objectValue },
                mark: row.dict("mark")
            )
        }
    }
    var next: String? { raw.text("next") }
    var allDone: Bool { raw.flag("all_done") }
    var skippedCount: Int { raw.int("skipped_n") ?? 0 }
}

struct StudioState {
    let raw: [String: JSONValue]

    var posture: Posture { Posture(raw: raw.text("posture")) }
    var mode: String { raw.str("mode") }
    var phase: String { raw.str("phase") }
    var build: String { raw.str("build") }
    var robotdOK: Bool { raw.flag("robotd_ok") }
    var present: Bool? { raw["present"]?.boolValue }
    var nameOnDuck: String? { raw.text("name_on_duck") }
    var update: [String: JSONValue] { raw.dict("update") }
    var startingSeconds: Double? { raw.num("starting_s") }
    var startingLong: Bool { raw.flag("starting_long") }
    var startError: String? { raw.text("start_error") }
    var jointsAgeMs: Double? { raw.num("joints_age_ms") }
    var controlFeatures: [String: JSONValue] { raw.dict("control_features") }
    var auth: [String: JSONValue] { raw.dict("auth") }
    var hasPassword: Bool? { raw["auth"]?["has_password"]?.boolValue }

    var battery: [String: JSONValue] { raw.dict("battery") }
    var batteryPct: Double? { battery.num("pct") }
    var batteryVolts: Double? { battery.num("volts") }
    var batteryMode: String? { battery.text("mode") }
    var batteryWhy: String? { battery.text("why") }

    var servos: [String: JSONValue] { raw.dict("servos") }
    var servosOnline: Int? { servos.int("online") }
    var servosTotal: Int? { servos.int("total") }
    var hottestServo: String? {
        guard let h = servos["hottest"]?.objectValue else { return nil }
        let name = h.text("name") ?? "?"
        guard let c = h.num("c") else { return name }
        return "\(name) \(Format.fixed(c, 0, unit: "°C"))"
    }
    var staleServos: [String] { servos.list("stale").compactMap(\.stringValue) }

    var imu: [String: JSONValue] { raw.dict("imu") }
    var imuStatus: String { imu.text("status") ?? "—" }
    var imuStatusLabel: String {
        switch imuStatus {
        case "ok": return L("正常")
        case "unverified": return L("方向未确认")
        case "frozen": return L("读数冻住")
        case "missing": return L("没读到")
        default: return L("未知")
        }
    }
    var imuStatusColor: Color {
        switch imuStatus {
        case "ok": return .green
        case "unverified": return .orange
        case "frozen", "missing": return .red
        default: return .secondary
        }
    }
    var imuSource: String? { imu.text("source") }
    var imuDiagnostic: JSONValue? { imu["diagnostic"] }
    var imuContextCurrent: Bool { imu.flag("context_current") }

    var pad: [String: JSONValue] { raw.dict("pad") }
    var padConnected: Bool { pad.flag("connected") }
    var padName: String? { pad.text("name") }
    var padDriver: String? { pad.text("driver") }
    var padEstopOK: Bool { pad.flag("estop_ok") }

    var cpu: [String: JSONValue] { raw.dict("cpu") }
    var cpuTemp: Double? { cpu.num("c") ?? cpu.num("temp_c") }
    var cpuThrottled: Bool { cpu.flag("throttled") }
    var cpuHot: Bool { cpu.flag("hot") }
    var cpuLimited: Bool { cpu.flag("limited") }
    var cpuKHz: Int? { cpu.int("khz") }

    var loop: [String: JSONValue] { raw.dict("loop") }
    var loopHz: Double? { loop.num("hz") }
    var loopTarget: Double? { loop.num("target") }
    var loopMissed: Int? { loop.int("missed") }

    var joints: [Double] {
        guard let arr = raw["joints"]?.arrayValue, arr.count == 15 else { return [] }
        return arr.compactMap(\.doubleValue)
    }
    var gravity: [Double]? {
        guard let arr = raw["gravity"]?.arrayValue, arr.count == 3 else { return nil }
        let g = arr.compactMap(\.doubleValue)
        return g.count == 3 ? g : nil
    }
    var tiltDeg: Double? { raw.num("tilt_deg") }

    var estop: [String: JSONValue] { raw.dict("estop") }
    var estopState: String { estop.text("state") ?? "unknown" }
    var estopWhy: String? { estop.text("why") }
    var estopConfirmed: Bool { estopState == "confirmed" }
    var estopUnavailable: Bool { estopState == "unavailable" }

    var autonomous: Bool { raw["autonomous"]?.truthy ?? false }
    var driver: [String: JSONValue] { raw.dict("driver") }
    var driverLabel: String {
        guard raw["driver"] != nil, !(raw["driver"]?.isNull ?? true) else { return L("当前操控：未知") }
        let source = driver["source"]?.stringValue
        var who: String
        switch source {
        case nil: who = L("无人")
        case "padd": who = L("手柄")
        case "autod": who = L("自主")
        case "studio": who = L("控制台")
        case .some(let s): who = s
        }
        let limited = driver.list("limited_by").contains { $0.stringValue == "deadman" }
        if limited { who += L("（暂停）") }
        return L("当前操控：%@", String(describing: who))
    }

    var todo: [TodoItem] {
        raw.list("todo").compactMap { value in
            guard let o = value.objectValue else { return nil }
            return TodoItem(id: o.text("key") ?? UUID().uuidString,
                            level: o.text("level") ?? "warn",
                            msg: o.text("msg") ?? "",
                            hint: o.text("hint") ?? "")
        }
    }

    var onboardingRaw: JSONValue? { raw["onboarding"] }
    var onboarding: OnboardingView? {
        guard let o = onboardingRaw?.objectValue else { return nil }
        return OnboardingView(raw: o)
    }

    var tuneReady: Bool? { raw["tune"]?["ready"]?.boolValue }

    var hold: [String: JSONValue]? { raw["hold"]?.objectValue }
    var guardInfo: [String: JSONValue]? { raw["guard"]?.objectValue }
    var servoSession: [String: JSONValue]? { raw["servo_session"]?.objectValue }
    var servoOrphan: [String: JSONValue]? { raw["servo_orphan"]?.objectValue }
    var servoHandbackNote: String? { raw.text("servo_handback_note") }
    var servoGivebackError: String? { raw.text("servo_giveback_error") }
    var servoGivebackHint: String? { raw.text("servo_giveback_hint") }
    var servoMarkerError: String? { raw.text("servo_marker_error") }
    var servoHandbackSeconds: Double? { raw.num("servo_handback_s") }
    var servoConflictSeconds: Double? { raw.num("servo_conflict_s") }
    var servoHelper: Bool { raw.flag("servo_helper") }

    var commit: [String: JSONValue] { raw.dict("commit") }
    var commitReady: Bool? { raw["commit"]?["ready"]?.boolValue }
    var commitJob: [String: JSONValue]? { raw["commit"]?["job"]?.objectValue }
    var commitItems: [[String: JSONValue]] { raw["commit"]?["items"]?.arrayValue?.compactMap(\.objectValue) ?? [] }

    var net: [String: JSONValue] { raw.dict("net") }
    var netKnown: Bool { net.flag("known") }

    var duck: [String: JSONValue] { raw.dict("duck") }
    var duckLabel: String? { duck.text("label") ?? duck.text("name") }
}

// MARK: - 舵机

struct ServoRow: Identifiable {
    let raw: [String: JSONValue]
    var id: Int { raw.int("id") ?? -1 }
    var nameCN: String { raw.text("cn") ?? raw.text("name") ?? "ID \(id)" }
    var nameEN: String { raw.text("en") ?? "servo_\(id)" }
    var group: String { raw.text("group") ?? "" }
    var direction: Int { raw.int("dir") ?? 1 }
    var rawPosition: Int? { raw.int("raw") }
    var deg: Double? { raw.num("deg") }
    var volts: Double? { raw.num("volt") }
    var temp: Double? { raw.num("temp") }
    var tempLimit: Double? { raw.num("temp_limit") }
    var load: Double? { raw.num("load") }
    var currentMA: Double? { raw.num("current_ma") }
    var status: String? { raw.text("status") }
    var moving: Double? { raw.num("moving") }
    var torque: Bool? { raw["torque"]?.truthy }
    var fresh: Bool { raw.flag("fresh") }
    var ageMs: Double? { raw.num("age_ms") }
    var p: Double? { raw.num("p") }
    var d: Double? { raw.num("d") }
    var i: Double? { raw.num("i") }
}

struct ServoSnapshot {
    let raw: [String: JSONValue]
    var state: String { raw.text("state") ?? "closed" }
    var isOpen: Bool { state == "open" }
    var error: String? { raw.text("error") }
    var sim: Bool { raw.flag("sim") }
    var source: String? { raw.text("source") }
    var port: String? { raw.text("port") }
    var idle: Bool { raw.flag("idle") }
    var rows: [ServoRow] {
        raw.list("rows").compactMap { value in
            guard let o = value.objectValue, o.int("id") != nil else { return nil }
            return ServoRow(raw: o)
        }
    }
    var online: Int? { raw.int("online") }
    var total: Int? { raw.int("total") }
    var avgVolts: Double? { raw.num("avg_volts") }
    var batteryPct: Double? { raw.num("battery_pct") }
    var poses: [JSONValue] { raw.list("poses") }
    var idleSupported: Bool { raw["idle_on"] != nil || raw["idle"] != nil }

    var groupRows: [(String, [ServoRow])] {
        let order = [L("左腿"), L("右腿"), L("头颈")]
        var map: [String: [ServoRow]] = [:]
        for row in rows {
            let key = row.group.isEmpty ? (row.id >= 30 ? L("头颈") : (row.id >= 20 ? L("左腿") : L("右腿"))) : row.group
            map[key, default: []].append(row)
        }
        return map.keys.sorted { a, b in
            let ia = order.firstIndex(of: a) ?? 99
            let ib = order.firstIndex(of: b) ?? 99
            return ia == ib ? a < b : ia < ib
        }.map { ($0, (map[$0] ?? []).sorted { $0.id < $1.id }) }
    }
}

// MARK: - IMU / 调参 / 手柄

struct IMUSnapshot {
    let raw: [String: JSONValue]
    var mode: String? { raw.text("mode") }
    var source: String? { raw.text("source") }
    var ready: Bool? { raw["ready"]?.boolValue }
    var valid: Bool? { raw["valid"]?.boolValue }
    var ageMs: Double? { raw.num("age_ms") }
    var valuesAgeMs: Double? { raw.num("values_age_ms") }
    var health: [String: JSONValue] { raw.dict("health") }
    var metadata: [String: JSONValue] { raw.dict("metadata") }
    var mount: [String: JSONValue] { raw.dict("mount") }
    var diagnostic: JSONValue? { raw["diagnostic"] }
    var gyro: [Double] { vector("gyro_rad_s", alt: "gyro", count: 3) }
    var accel: [Double] { vector("accel_m_s2", alt: nil, count: 3) }
    var quaternion: [Double] { vector("quaternion_wxyz", alt: "quat", count: 4) }
    var gravity: [Double] { raw["gravity"]?.arrayValue?.compactMap(\.doubleValue) ?? [] }
    var temperature: Double? { raw.num("temperature_c") }
    var hold: [String: JSONValue] { raw.dict("hold") }
    var detected: [String: JSONValue] { raw.dict("detected") }
    var job: [String: JSONValue]? { raw["job"]?.objectValue }
    var redo: JSONValue? { raw["redo"] }
    var profileSelection: JSONValue? { raw["profile_selection"] }
    var configuredProfile: String? { raw.text("configured_imu_profile") }
    var profileError: String? { raw.text("profile_error") }
    var metadataError: String? { raw.text("metadata_error") }

    private func vector(_ key: String, alt: String?, count: Int) -> [Double] {
        for k in [key, alt].compactMap({ $0 }) {
            if let arr = raw[k]?.arrayValue, arr.count == count {
                let vals = arr.compactMap(\.doubleValue)
                if vals.count == count { return vals }
            }
        }
        return []
    }
}

struct TuneSnapshot {
    let raw: [String: JSONValue]
    var ready: Bool { raw.flag("ready") }
    var cap: [String: JSONValue] { raw.dict("cap") }
    var run: [String: JSONValue] { raw.dict("run") }
    var feel: [String: JSONValue] { raw.dict("feel") }
    var models: [JSONValue] { raw.list("models") }
}

struct PadSnapshot {
    let raw: [String: JSONValue]
    var status: [String: JSONValue] { raw.dict("status") }
    var live: [String: JSONValue] { raw.dict("live") }
    var estop: [String: JSONValue] { raw.dict("estop") }
    var motion: [String: JSONValue] { raw.dict("motion") }
    var pads: [[String: JSONValue]] { status["pads"]?.arrayValue?.compactMap(\.objectValue) ?? [] }
    var deviceName: String? { live["device"]?["name"]?.stringValue }
    var buttons: [String: JSONValue] { live.dict("buttons") }
    var axes: [String: JSONValue] { live.dict("axes") }
    var mode: String? { motion.text("mode") }
    var motionState: String? { motion.text("state") }
    var skills: [[String: JSONValue]] { motion["skills"]?.arrayValue?.compactMap(\.objectValue) ?? [] }
    var actionsList: [[String: JSONValue]] { motion["actions"]?.arrayValue?.compactMap(\.objectValue) ?? [] }
    var combos: [[String: JSONValue]] { motion["combos"]?.arrayValue?.compactMap(\.objectValue) ?? [] }
    var sounds: [[String: JSONValue]] { motion["sounds"]?.arrayValue?.compactMap(\.objectValue) ?? [] }
    var recordings: [[String: JSONValue]] { motion["recordings"]?.arrayValue?.compactMap(\.objectValue) ?? [] }
    var available: Bool { raw["available"]?.boolValue ?? status["available"]?.boolValue ?? !raw.isEmpty }
}

// MARK: - 日志 / 提交

struct LogEntry: Identifiable {
    let id: String
    let raw: [String: JSONValue]
    var at: Double? { raw.num("at") ?? raw.num("ts") }
    var level: String { raw.text("level") ?? "info" }
    var cat: String { raw.text("cat") ?? raw.text("category") ?? "" }
    var msg: String { raw.text("msg") ?? raw.text("message") ?? JSONValue.object(raw).prettyDescription }
    var rawText: String? { raw.text("raw") }
    var hint: String? { raw.text("hint") }
    var step: String? { raw.text("step") }
    /// 服务端日志条目用 `t` 放已格式化的时间字符串；也兼容 `at`/`ts` 时间戳。
    var time: String {
        if let text = raw.text("t"), !text.isEmpty { return text }
        if let at = at { return Format.time(at) }
        return "—"
    }
    var levelColor: Color {
        switch level.lowercased() {
        case "error", "err": return .red
        case "warn", "warning": return .orange
        default: return .secondary
        }
    }
    var line: String {
        var parts = [time]
        if !cat.isEmpty { parts.append("[\(cat)]") }
        parts.append(msg)
        if let step, !step.isEmpty { parts.append(L("· 步骤：%@", String(describing: step))) }
        if let hint, !hint.isEmpty { parts.append("· \(hint)") }
        if let rawText, !rawText.isEmpty { parts.append(L("· 原文：%@", String(describing: rawText))) }
        return parts.joined(separator: " ")
    }
}

struct CommitProgress {
    var phase: String
    var msg: String
    var ok: Bool?
    var reason: String?
    var detail: [String: JSONValue]
    var at: Date = Date()

    var isFinished: Bool { phase == "done" || phase == "failed" }
    var title: String {
        switch phase {
        case "started": return L("开始写进主程序")
        case "running": return L("正在写入…")
        case "done": return L("写入完成")
        case "failed": return L("写入失败")
        default: return phase
        }
    }
}
