import Foundation

/// App Store 审核 / 无硬件体验用的内置演示数据。
/// 所有内容都是本地样例，不会访问网络或控制真实机器人。
enum DemoData {
    static let build = "demo-2026.12.17"

    struct ServoDef {
        let id: Int
        let cn: String
        let en: String
        let group: String
        let offset: Int
    }

    static let servoDefs: [ServoDef] = [
        ServoDef(id: 20, cn: "左髋偏航", en: "left_hip_yaw", group: "左腿", offset: 0),
        ServoDef(id: 21, cn: "左髋横滚", en: "left_hip_roll", group: "左腿", offset: -19),
        ServoDef(id: 22, cn: "左髋俯仰", en: "left_hip_pitch", group: "左腿", offset: -100),
        ServoDef(id: 23, cn: "左膝", en: "left_knee", group: "左腿", offset: -1),
        ServoDef(id: 24, cn: "左踝", en: "left_ankle", group: "左腿", offset: 99),
        ServoDef(id: 10, cn: "右髋偏航", en: "right_hip_yaw", group: "右腿", offset: 0),
        ServoDef(id: 11, cn: "右髋横滚", en: "right_hip_roll", group: "右腿", offset: 19),
        ServoDef(id: 12, cn: "右髋俯仰", en: "right_hip_pitch", group: "右腿", offset: 100),
        ServoDef(id: 13, cn: "右膝", en: "right_knee", group: "右腿", offset: 1),
        ServoDef(id: 14, cn: "右踝", en: "right_ankle", group: "右腿", offset: -99),
        ServoDef(id: 30, cn: "颈部俯仰", en: "neck_pitch", group: "头颈", offset: 40),
        ServoDef(id: 31, cn: "头部俯仰", en: "head_pitch", group: "头颈", offset: 30),
        ServoDef(id: 32, cn: "头部偏航", en: "head_yaw", group: "头颈", offset: 0),
        ServoDef(id: 33, cn: "头部横滚", en: "head_roll", group: "头颈", offset: 0),
        ServoDef(id: 34, cn: "嘴巴", en: "mouth", group: "头颈", offset: 0)
    ]

    // MARK: - 状态与快照

    static let standJoints: [Double] = [0.0, -0.0873, -0.4579, -0.0049, 0.453, 0.3491, 0.3491, 0.0, 0.0, 0.02,
                                        0.0, 0.0873, 0.4579, 0.0049, -0.453]
    static let sitJoints: [Double] = [0.0, 0.0, -0.5236, 1.0472, 0.0, 0.5, 1.2, 0.0, 0.0, 0.01,
                                      0.0, 0.0, 0.5236, -1.0472, 0.0]
    static let limpJoints: [Double] = [0.0, 0.0, -0.25, 0.50, 0.0, 0.15, 0.25, 0.0, 0.0, 0.03,
                                       0.0, 0.0, 0.25, -0.50, 0.0]

    static func stateRaw(posture: String = "holding", autonomous: Bool = false) -> [String: JSONValue] {
        let joints: [Double]
        switch posture {
        case "sitting": joints = sitJoints
        case "limp": joints = limpJoints
        default: joints = standJoints
        }
        return [
            "posture": .string(posture),
            "mode": .string("motion"),
            "phase": .string("control"),
            "build": .string(build),
            "robotd_ok": .bool(true),
            "present": .bool(true),
            "duck": .object(["label": .string("演示鸭"), "hostname": .string("demo-duck")]),
            "joints": .array(joints.map { .number($0) }),
            "gravity": .array([0, 0, -1].map { .number(Double($0)) }),
            "tilt_deg": .number(1.2),
            "autonomous": .bool(autonomous),
            "estop": .object(["state": .string("confirmed"), "why": .string("演示模式：未连接真实机器人")]),
            "driver": .object(["source": .string("studio"), "limited_by": .array([])]),
            "battery": .object([
                "pct": .number(86), "volts": .number(8.05), "mode": .string("calm"),
                "preset": .string("2s_liion"), "why": .string("演示数据，不是真实电量")
            ]),
            "servos": .object([
                "online": .number(15), "total": .number(15),
                "hottest": .object(["name": .string("左髋俯仰"), "c": .number(38.5)]),
                "stale": .array([])
            ]),
            "imu": .object([
                "status": .string("ok"), "source": .string("演示 IMU"), "context_current": .bool(true)
            ]),
            "pad": .object([
                "connected": .bool(true), "name": .string("演示手柄"),
                "driver": .string("demo"), "estop_ok": .bool(true)
            ]),
            "cpu": .object([
                "c": .number(45.2), "throttled": .bool(false), "hot": .bool(false),
                "limited": .bool(false), "khz": .number(1_800_000)
            ]),
            "loop": .object(["hz": .number(100.2), "target": .number(100), "missed": .number(0)]),
            "todo": .array([]),
            "onboarding": .object([
                "header": .object(["ok": .bool(true), "text": .string("演示模式：6 步样例已准备完成")]),
                "rows": .array([
                    .object(["key": .string("servo_zero"), "title": .string("舵机零位"), "state": .string("ok"),
                             "text": .string("演示数据"), "mark": .object([:])]),
                    .object(["key": .string("imu"), "title": .string("IMU 方向"), "state": .string("ok"),
                             "text": .string("演示数据"), "mark": .object([:])]),
                    .object(["key": .string("commit"), "title": .string("写进主程序"), "state": .string("ok"),
                             "text": .string("演示数据"), "mark": .object([:])])
                ]),
                "next": .string(""), "all_done": .bool(true), "skipped_n": .number(0)
            ]),
            "update": .object(["available": .bool(false), "note": .string("演示模式")]),
            "commit": .object([
                "ready": .bool(true),
                "items": .array([
                    .object(["label": .string("舵机零位"), "ok": .bool(true), "text": .string("演示模式：样例准备项")]),
                    .object(["label": .string("IMU 方向"), "ok": .bool(true), "text": .string("演示模式：样例准备项")])
                ])
            ]),
            "net": .object([
                "known": .bool(true), "mode": .string("wifi"), "ssid": .string("Demo WiFi"),
                "ip4": .string("192.168.1.100"), "ip_now": .string("192.168.1.100"),
                "hostname": .string("demo-duck"), "signal": .number(82),
                "url_host": .string("http://demo-duck:8000"), "url_local": .string("http://demo-duck.local:8000"),
                "hotspot": .object(["ssid": .string("Microduck-demo"), "ip": .string("10.42.0.1"), "psk": .string("microduck")]),
                "urls": .array([
                    .object(["kind": .string("ip"), "url": .string("http://192.168.1.100:8000/"), "note": .string("演示地址")])
                ]),
                "last_try": .object(["ok": .bool(true), "ssid": .string("Demo WiFi"), "ip4": .string("192.168.1.100")])
            ])
        ]
    }

    static func servoRows(torqueOn: Bool = true) -> [[String: JSONValue]] {
        servoDefs.map { def in
            let raw = 2048 + def.offset
            let deg = Double(def.offset) * 360.0 / 4096.0
            let temp = def.id == 22 ? 38.5 : (def.id == 12 ? 37.2 : 34.0 + Double(def.id % 5) * 0.6)
            return [
                "id": .number(Double(def.id)),
                "cn": .string(def.cn),
                "en": .string(def.en),
                "group": .string(def.group),
                "dir": .number(1),
                "raw": .number(Double(raw)),
                "deg": .number(deg),
                "volt": .number(8.03 + Double(def.id % 3) * 0.02),
                "temp": .number(temp),
                "temp_limit": .number(65),
                "load": .number(0.08),
                "current_ma": .number(120),
                "status": .string("正常（演示）"),
                "moving": .number(0),
                "torque": .bool(torqueOn),
                "fresh": .bool(true),
                "age_ms": .number(60),
                "p": .number(5), "d": .number(0), "i": .number(0)
            ]
        }
    }

    static func servoSnapshot(torqueOn: Bool = true) -> [String: JSONValue] {
        [
            "state": .string("open"), "port": .string("/dev/ttyS2"), "source": .string("演示模式"),
            "sim": .bool(true), "idle": .bool(true), "idle_on": .bool(false),
            "online": .number(15), "total": .number(15), "avg_volts": .number(8.05), "battery_pct": .number(86),
            "rows": .array(servoRows(torqueOn: torqueOn).map { .object($0) }),
            "poses": .array(demoPoses().map { .object($0) })
        ]
    }

    static func demoPoses() -> [[String: JSONValue]] {
        [
            ["name": .string("演示：站姿"), "file": .string("demo-stand.json"), "time": .string("2026-12-17 15:00:00")],
            ["name": .string("演示：坐姿"), "file": .string("demo-sit.json"), "time": .string("2026-12-17 14:58:00")]
        ]
    }

    static func imu() -> [String: JSONValue] {
        [
            "mode": .string("demo"), "source": .string("演示 IMU"), "ready": .bool(true), "valid": .bool(true),
            "age_ms": .number(42), "values_age_ms": .number(50), "temperature_c": .number(36.5),
            "gravity": .array([0, 0, -1].map { .number(Double($0)) }),
            "accel_m_s2": .array([0, 0, 9.81].map { .number($0) }),
            "gyro_rad_s": .array([0, 0, 0].map { .number($0) }),
            "quaternion_wxyz": .array([1, 0, 0, 0].map { .number(Double($0)) }),
            "mount": .object([
                "quat": .array([0.7071068, 0.0, 0.7071068, 0.0].map { .number($0) }),
                "verified": .bool(true)
            ]),
            "health": .object(["ok": .bool(true), "calibrated": .bool(true), "note": .string("演示数据")]),
            "detected": .object(["chip": .string("demo-imu"), "protocol": .string("demo")]),
            "diagnostic": .object(["note": .string("演示模式：IMU 数据为固定样例")]),
            "redo": .object(["active": .bool(false)]),
            "coarse_sampling": .object(["active": .bool(false)]),
            "profile_selection": .object(["profile": .string("legacy"), "pending": .bool(false)])
        ]
    }

    static func tune() -> [String: JSONValue] {
        [
            "ready": .bool(true),
            "cap": .object([
                "can_edit": .bool(false), "why": .string("演示模式：只读展示，不会修改真实参数"), "build": .string(build)
            ]),
            "run": .object(["phase": .string("holding"), "hz": .number(100.2), "temp_c": .number(45.2)]),
            "feel": .object(["step_height": .number(0.035), "walk_speed": .number(0.12)]),
            "models": .array([
                .object(["slot": .string("demo"), "label": .string("演示模型"), "model_id": .string("demo-model")])
            ])
        ]
    }

    static func pad() -> [String: JSONValue] {
        [
            "available": .bool(true),
            "status": .object([
                "available": .bool(true),
                "pads": .array([
                    .object(["name": .string("演示手柄"), "connected": .bool(true), "driver": .string("demo")])
                ])
            ]),
            "live": .object([
                "device": .object(["name": .string("演示手柄")]),
                "buttons": .object(["a": .bool(false), "b": .bool(false), "x": .bool(false), "y": .bool(false),
                                    "lb": .bool(false), "rb": .bool(false), "menu": .bool(false)]),
                "axes": .object(["lx": .number(0), "ly": .number(0), "rx": .number(0), "ry": .number(0)])
            ]),
            "estop": .object(["state": .string("confirmed")]),
            "motion": .object([
                "mode": .string("drive"), "state": .string("idle"),
                "skills": .array([
                    .object(["name": .string("roulade"), "label": .string("前滚翻")]),
                    .object(["name": .string("ground_pick"), "label": .string("低头捡东西")])
                ]),
                "actions": .array([]), "combos": .array([]), "sounds": .array([]), "recordings": .array([])
            ])
        ]
    }

    static func logs() -> [[String: JSONValue]] {
        [
            ["id": .string("demo-log-1"), "t": .string("15:00:02.120"), "level": .string("info"), "cat": .string("连接"),
             "msg": .string("演示模式已启动：以下日志为内置样例")],
            ["id": .string("demo-log-2"), "t": .string("15:00:01.880"), "level": .string("info"), "cat": .string("总线"),
             "msg": .string("舵机总线演示快照：在线 15 / 15")],
            ["id": .string("demo-log-3"), "t": .string("15:00:01.520"), "level": .string("info"), "cat": .string("IMU"),
             "msg": .string("IMU 演示读数正常，安装方向已验证")],
            ["id": .string("demo-log-4"), "t": .string("15:00:01.010"), "level": .string("info"), "cat": .string("系统"),
             "msg": .string("Studio 演示数据加载完成（build \(build)）")]
        ]
    }

    static func logEntries() -> [LogEntry] {
        logs().enumerated().map { index, raw in
            var item = raw
            item["id"] = .string("demo-log-\(index + 1)")
            return LogEntry(id: "demo-log-\(index + 1)", raw: item)
        }
    }

    // MARK: - HTTP 演示响应

    static func modelsView() -> [String: JSONValue] {
        [
            "build": .string(build),
            "capabilities": .object([
                "select": .bool(false), "rename": .bool(false), "delete": .bool(false), "import": .bool(false),
                "reason": .string("演示模式：模型库只读展示，不会修改真实模型")
            ]),
            "loaded_skills": .array([.string("stand"), .string("sit"), .string("roulade"), .string("ground_pick")]),
            "action_limit": .number(24),
            "actions": .array([
                .object(["id": .string("demo-stand"), "name": .string("站起来"), "skill": .string("stand"),
                         "loaded": .bool(true), "state": .string("loaded"), "kind": .string("action")]),
                .object(["id": .string("demo-roulade"), "name": .string("前滚翻"), "skill": .string("roulade"),
                         "loaded": .bool(true), "state": .string("loaded"), "kind": .string("action")]),
                .object(["id": .string("demo-ground"), "name": .string("低头捡东西"), "skill": .string("ground_pick"),
                         "loaded": .bool(true), "state": .string("loaded"), "kind": .string("action")])
            ]),
            "manual_actions": .array([
                .object(["name": .string("挥挥手"), "skill": .string("wave"), "state": .string("loaded"), "kind": .string("manual")])
            ]),
            "skill_durations": .object([
                "stand": .number(1.2), "sit": .number(1.5), "roulade": .number(2.6), "ground_pick": .number(2.2)
            ]),
            "slots": .array([
                .object(["slot": .string("default"), "label": .string("默认槽位"), "model_id": .string("demo-model"),
                         "default_id": .string("demo-model"), "is_default": .bool(true), "path": .string("/models/demo")]),
                .object(["slot": .string("backup"), "label": .string("备用槽位"), "model_id": .string("demo-model-b"),
                         "default_id": .string("demo-model"), "is_default": .bool(false), "path": .string("/models/demo-b")])
            ]),
            "items": .array([
                .object(["id": .string("demo-model"), "name": .string("演示模型"), "source": .string("builtin"),
                         "slots": .array([.string("default")]), "allowed_slots": .array([.string("default"), .string("backup")]),
                         "can_delete": .bool(false), "running": .bool(true), "installed": .bool(true),
                         "sha12": .string("demo12345678"), "path": .string("/models/demo")]),
                .object(["id": .string("demo-model-b"), "name": .string("演示备用模型"), "source": .string("import"),
                         "slots": .array([.string("backup")]), "allowed_slots": .array([.string("backup")]),
                         "can_delete": .bool(false), "running": .bool(false), "installed": .bool(true),
                         "sha12": .string("backup123456"), "path": .string("/models/demo-b")])
            ]),
            "bindings": .array([
                .object(["button": .string("A"), "slot": .string("default"), "skill": .string("stand"),
                         "label": .string("站起"), "overridden": .bool(false)]),
                .object(["button": .string("B"), "slot": .string("default"), "skill": .string("sit"),
                         "label": .string("坐下"), "overridden": .bool(false)])
            ])
        ]
    }

    static func moreMotions() -> [String: JSONValue] {
        [
            "state": .string("idle"),
            "motions": .array([
                .object(["key": .string("stand_up"), "name": .string("倒立"), "label": .string("倒立"),
                         "desc": .string("演示模式：不会驱动真实机器人"), "p": .number(16)]),
                .object(["key": .string("jump"), "name": .string("跳"), "label": .string("跳"),
                         "desc": .string("演示模式：不会驱动真实机器人"), "p": .number(18)])
            ])
        ]
    }

    static func playView() -> [String: JSONValue] {
        [
            "build": .string(build),
            "switches": .object([
                "laser_track": .bool(false), "follow": .bool(false), "autonomous": .bool(false),
                "chorale_accept": .bool(false), "chorale": .bool(false), "idle": .bool(false)
            ]),
            "features": .object([
                "laser_track": .bool(true), "follow": .bool(true), "autonomous": .bool(true),
                "chorale": .bool(true), "idle": .bool(true), "camera_ae": .bool(false)
            ]),
            "sections": .object([
                "laser": .object(["live": .bool(true), "values": .object(["enabled": .bool(false), "gain": .number(50)]),
                                  "ranges": .object(["gain": .array([.number(0), .number(100)])])]),
                "follow": .object(["live": .bool(true), "values": .object(["enabled": .bool(false), "distance_cm": .number(60)]),
                                   "ranges": .object(["distance_cm": .array([.number(30), .number(150)])])]),
                "autonomous": .object(["live": .bool(true), "values": .object(["enabled": .bool(false)]), "ranges": .object([:])]),
                "idle": .object(["live": .bool(true), "values": .object(["enabled": .bool(false)]), "ranges": .object([:])]),
                "chorale": .object(["live": .bool(true), "values": .object(["enabled": .bool(false)]), "ranges": .object([:])]),
                "camera_ae": .object(["live": .bool(false), "values": .object(["enabled": .bool(false), "max_exposure": .number(1200)]),
                                      "ranges": .object(["max_exposure": .array([.number(100), .number(5000)])])])
            ])
        ]
    }

    static func padKeysView() -> [String: JSONValue] {
        let config: [String: JSONValue] = [
            "keys": .object(["a": .string("stand"), "b": .string("sit"), "x": .string("walk"), "y": .string("stop")]),
            "sticks": .object(["left": .string("drive"), "right": .string("head")])
        ]
        return [
            "supported": .bool(true), "multi_key": .bool(true),
            "effective": .object(["source": .string("factory"), "config": .object(config)]),
            "file": .object(["path": .string("/var/lib/microduck-studio/pad-keys.json"), "config": .object(config)])
        ]
    }

    static func cameraView() -> [String: JSONValue] {
        [
            "power": .string("on"), "state": .string("ready"), "source": .string("demo（演示数据）"),
            "connected": .bool(true), "age_ms": .number(120),
            "auto": .object(["enabled": .bool(true), "max_exposure": .number(1200), "note": .string("演示数据")])
        ]
    }

    static func tofView() -> [String: JSONValue] {
        let distances = (0..<64).map { 420 + (($0 * 37) % 480) }
        let statuses = [Int](repeating: 5, count: 64)
        return [
            "power": .string("on"), "state": .string("ready"), "sensor": .string("demo-tof"), "simulated": .bool(true),
            "hz": .number(10), "seq": .number(42), "age_ms": .number(80),
            "valid_count": .number(64), "nearest_mm": .number(Double(distances.min() ?? 0)), "farthest_mm": .number(Double(distances.max() ?? 0)),
            "distance_mm": .array(distances.map { .number(Double($0)) }),
            "status": .array(statuses.map { .number(Double($0)) })
        ]
    }

    static func updatesView() -> [String: JSONValue] {
        [
            "ok": .bool(true), "available": .bool(true), "busy": .bool(false),
            "installed": .string("2026.12.9"), "source_state": .string("up_to_date"),
            "online_update": .bool(false), "downloaded": .bool(false), "staged": .bool(false),
            "ready": .bool(false), "can_rollback": .bool(false), "job": .object([:]),
            "native": .object([
                "active": .bool(false), "available": .bool(false), "supported": .bool(false),
                "service_available": .bool(false), "phase": .string("idle"), "mode": .string("motion"),
                "current": .bool(false), "restorable": .bool(false), "submitting": .bool(false),
                "request_error": .string("演示模式：不会执行真实更新或查询远端发布源")
            ])
        ]
    }

    static func batteryView() -> [String: JSONValue] {
        let settings: [String: JSONValue] = [
            "preset": .string("2s_liion"), "warn_pct": .number(30), "red_pct": .number(15),
            "load_floor_v": .number(6.9), "cal_offset_v": .number(0.0)
        ]
        return [
            "settings": .object(settings), "defaults": .object(settings),
            "ranges": .object([
                "warn_pct": .array([.number(15), .number(60)]),
                "red_pct": .array([.number(5), .number(40)]),
                "load_floor_v": .array([.number(6.6), .number(7.4)]),
                "cal_offset_v": .array([.number(-0.5), .number(0.5)])
            ]),
            "presets": .object([
                "2s_liion": .string("2S 锂电（演示）"), "bench": .string("台架电源（演示）")
            ])
        ]
    }

    static func checkView() -> [String: JSONValue] {
        [
            "actions": .array([
                .object(["key": .string("stand"), "label": .string("站着不动"), "ref": .bool(false)]),
                .object(["key": .string("walk"), "label": .string("走路"), "ref": .bool(false)])
            ]),
            "drive": .object([
                "ok": .bool(false), "why": .string("演示模式不会驱动真实机器人"), "actions": .array([.string("forward")]),
                "pct": .array([.number(20), .number(100)]), "hold": .array([.number(1), .number(10)])
            ]),
            "records": .array([
                .object(["id": .string("demo-rec"), "label": .string("站着不动（演示）"),
                         "at": .number(Date().timeIntervalSince1970 - 600), "seconds": .number(3.0),
                         "frames": .number(300), "note": .string("演示样例")])
            ])
        ]
    }

    static func checkRecord() -> [String: JSONValue] {
        [
            "meta": .object([
                "id": .string("demo-rec"), "label": .string("站着不动（演示）"),
                "at": .number(Date().timeIntervalSince1970 - 600), "seconds": .number(3.0), "frames": .number(300),
                "note": .string("演示样例"), "landing": .object(["fwd_cm": .number(0), "left_cm": .number(0)]),
                "summary": .object(["max_tilt_deg": .number(2.1), "note": .string("演示数据")])
            ]),
            "report": .object([
                "ok": .bool(true), "notes": .array([.string("演示模式：样例报告，不来自真实机器人")]),
                "body": .object(["pitch_deg": .number(1.2), "roll_deg": .number(0.8)]),
                "joints": .array([]), "pairs": .array([])
            ])
        ]
    }

    static func microphoneView(selfTest: Bool = false) -> [String: JSONValue] {
        [
            "microphone_source": .string("demo"), "capture_state": .string("idle"),
            "self_test": .bool(selfTest), "listening": .bool(false), "level": .number(0.0),
            "warning": .string("演示模式：麦克风状态为样例数据")
        ]
    }

    static func microphoneTestView() -> [String: JSONValue] {
        ["self_test": .bool(false), "listening": .bool(false), "note": .string("演示模式")]
    }

    static func voiceBluetoothView() -> [String: JSONValue] {
        [
            "scan": .object(["running": .bool(false), "devices": .array([])]),
            "devices": .array([]),
            "configured": .object([:]),
            "component": .object(["state": .string("就绪（演示）"), "ready": .bool(true)])
        ]
    }

    static func sshView() -> [String: JSONValue] {
        [
            "password_login": .bool(false), "ssh_active": .bool(true), "keys": .number(0),
            "key_list": .array([]), "user": .string("radxa")
        ]
    }

    static func networkScan() -> [String: JSONValue] {
        [
            "networks": .array([
                .object(["ssid": .string("Demo WiFi"), "signal": .number(82), "security": .string("wpa_psk"), "saved": .bool(true)]),
                .object(["ssid": .string("Home-2.4G"), "signal": .number(64), "security": .string("wpa_psk"), "saved": .bool(false)])
            ]),
            "cached": .bool(false), "scan_at": .number(Date().timeIntervalSince1970)
        ]
    }
}
