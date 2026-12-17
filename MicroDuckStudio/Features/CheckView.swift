import SwiftUI

/// 走路体检：check.op 录段、报告、固定指令走、记录管理与导出（导出数据在页内展示，可复制）。
/// 与官方完整图表（步态拆解、多段对比）相比，这里提供精简报告（partial）。
struct CheckView: View {
    @EnvironmentObject var client: StudioClient
    @State private var view: [String: JSONValue]?
    @State private var recording: [String: JSONValue]?
    @State private var openRecord: [String: JSONValue]?
    @State private var busyKey: String?
    @State private var message: String?
    @State private var messageOK = true
    @State private var driveAction = "forward"
    @State private var drivePct = "70"
    @State private var driveSeconds = "4"
    @State private var editFwd = ""
    @State private var editLeft = ""
    @State private var editNote = ""

    private var st: StudioState? { client.state }
    private var isDriving: Bool { recording?["drive"]?.objectValue != nil }

    private var actions: [[String: JSONValue]] {
        view?["actions"]?.arrayValue?.compactMap(\.objectValue) ?? []
    }
    private var records: [[String: JSONValue]] {
        view?["records"]?.arrayValue?.compactMap(\.objectValue) ?? []
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .warn, text: "体检会真实驱动鸭子，请先确认周围空间")
                liveHeader
                recordCard
                fixedDriveCard
                openReportCard
                recordsCard
                RawJSONDisclosure(title: "体检快照（check.op view）", value: view.map { .object($0) })
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .refreshable { await load() }
        .task {
            await load()
            if let rec = view?["recording"]?.objectValue { recording = rec }
        }
        .task(id: recording != nil) {
            guard recording != nil else { return }
            while !Task.isCancelled && recording != nil {
                await pollStatus()
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
        }
        .task(id: isDriving) {
            guard isDriving else { return }
            while !Task.isCancelled && isDriving {
                _ = await client.cmd("check.op", ["op": "drive_hb"], timeout: 3)
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        .onDisappear {
            if recording != nil || isDriving {
                Task { _ = await client.cmd("check.op", ["op": "drive_stop"], timeout: 5) }
            }
        }
    }

    // MARK: - 头部

    private var liveHeader: some View {
        StudioCard("现在", systemImage: "figure.walk.motion", trailing: AnyView(
            Pill(text: st?.posture.label ?? "未读到", color: st?.posture.tint ?? .secondary, systemImage: st?.posture.symbol)
        )) {
            InfoRow(label: "姿势", value: st?.posture.label ?? "—", systemImage: "figure.stand")
            if let g = st?.gravity, g.count == 3 {
                InfoRow(label: "重力", value: g.map { Format.fixed($0, 2) }.joined(separator: ", "), systemImage: "arrow.down", monospaced: true)
            }
            if let tilt = st?.tiltDeg {
                InfoRow(label: "倾角", value: Format.fixed(tilt, 1, unit: "°"), systemImage: "angle")
            }
            if let msg = message {
                Banner(kind: messageOK ? .ok : .warn, text: msg)
            }
        }
    }

    // MARK: - 录一段

    private var recordCard: some View {
        StudioCard("录一段", systemImage: "record.circle") {
            if let rec = recording {
                if let drive = rec["drive"]?.objectValue {
                    drivingView(rec: rec, drive: drive)
                } else {
                    recordingView(rec)
                }
            } else {
                let refActions = actions.filter { $0.flag("ref") }
                let normalActions = actions.filter { !$0.flag("ref") }
                if !refActions.isEmpty {
                    actionGroup("量 IMU", refActions)
                }
                if !normalActions.isEmpty {
                    actionGroup("站和走", normalActions)
                } else if actions.isEmpty {
                    Text("暂无可用体检动作").foregroundStyle(.orange)
                }
            }
        }
    }

    private func actionGroup(_ title: String, _ items: [[String: JSONValue]]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, a in
                    let key = a.text("key") ?? ""
                    ActionButton(title: a.text("label") ?? key, systemImage: "record.circle", tint: .blue,
                                 busy: busyKey == "start-\(key)", disabled: busyKey != nil || key.isEmpty || !client.connection.isOpen) {
                        startAction(key)
                    }
                }
            }
        }
    }

    private func recordingView(_ rec: [String: JSONValue]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在录「\(rec.text("label") ?? "动作")」").font(.subheadline.weight(.semibold))
            }
            InfoRow(label: "已录", value: "\(Format.fixed(rec.num("seconds") ?? 0, 1, unit: " 秒")) · \(rec.int("frames") ?? 0) 帧", systemImage: "timer")
            HStack(spacing: 8) {
                ActionButton(title: "结束并保存", systemImage: "stop.circle.fill", tint: .green, prominent: true,
                             busy: busyKey == "stop-save", disabled: busyKey != nil) {
                    Task { await stopRecording(discard: false) }
                }
                ActionButton(title: "丢掉这一段", systemImage: "trash.fill", tint: .red,
                             busy: busyKey == "stop-discard", disabled: busyKey != nil) {
                    Task { await stopRecording(discard: true) }
                }
            }
        }
    }

    private func drivingView(rec: [String: JSONValue], drive: [String: JSONValue]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("按固定指令走「\(rec.text("label") ?? "动作")」").font(.subheadline.weight(.semibold))
            }
            InfoRow(label: "阶段", value: drive.text("phase") ?? "—", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
            InfoRow(label: "剩余", value: Format.fixed(drive.num("left_s") ?? 0, 1, unit: " 秒"), systemImage: "timer")
            InfoRow(label: "参数", value: "满杆 \(Format.fixed(drive.num("pct") ?? 0, 0, unit: "%")) · 保持 \(Format.fixed(drive.num("hold_s") ?? 0, 1, unit: " 秒"))", systemImage: "slider.horizontal.3")
            ActionButton(title: "停（归零，记录照样保存）", systemImage: "stop.fill", tint: .red, prominent: true,
                         busy: busyKey == "drive-stop", disabled: busyKey != nil) {
                run("drive-stop") { await client.cmd("check.op", ["op": "drive_stop"], timeout: 8) }
            }
        }
    }

    // MARK: - 固定指令走

    private var fixedDriveCard: some View {
        StudioCard("按固定指令走", systemImage: "point.topleft.down.to.point.bottomright.curvepath.fill") {
            if let drive = view?["drive"]?.objectValue {
                let acts = drive["actions"]?.arrayValue?.compactMap(\.stringValue) ?? []
                let ok = drive.flag("ok")
                let standing = st?.posture == .policy
                if !ok, let why = drive.text("why"), !why.isEmpty {
                    Banner(kind: .warn, text: why)
                } else if !standing {
                    Banner(kind: .warn, text: "先让鸭子站起来并启动走路策略（现在：\(st?.posture.label ?? "未知")）")
                }
                if !acts.isEmpty {
                    Picker("动作", selection: $driveAction) {
                        ForEach(acts, id: \.self) { key in
                            Text(actionLabel(key)).tag(key)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                HStack(spacing: 8) {
                    LabeledTextField(label: "速度 % 满杆", text: $drivePct, placeholder: "70", keyboard: .numberPad)
                    LabeledTextField(label: "保持 秒", text: $driveSeconds, placeholder: "4", keyboard: .decimalPad)
                }
                ActionButton(title: "按固定指令开始走", systemImage: "play.fill", tint: .orange, prominent: true,
                             busy: busyKey == "drive-start", disabled: busyKey != nil || !ok || !standing || recording != nil) {
                    startFixedDrive()
                }
            }
        }
    }

    // MARK: - 打开的报告

    @ViewBuilder
    private var openReportCard: some View {
        if let open = openRecord {
            let meta = open.dict("meta")
            let report = open.dict("report")
            StudioCard("报告：\(meta.text("label") ?? "记录")", systemImage: "doc.text.magnifyingglass", trailing: AnyView(
                Button("收起") { openRecord = nil }.font(.caption.weight(.semibold))
            )) {
                if let at = meta.num("at") {
                    InfoRow(label: "时间", value: Format.time(at), systemImage: "clock")
                }
                InfoRow(label: "时长 / 帧数", value: "\(Format.fixed(meta.num("seconds") ?? 0, 1, unit: " 秒")) · \(meta.int("frames") ?? 0) 帧", systemImage: "timer")
                if let ok = report["ok"]?.boolValue {
                    Banner(kind: ok ? .ok : .warn, text: ok ? "后端已算出报告" : (report.text("why") ?? "这一段没算出来"))
                }
                if let notes = report["notes"]?.arrayValue, !notes.isEmpty {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, n in
                        Text("• \(n.stringValue ?? n.encodedString())").font(.caption).foregroundStyle(.orange)
                    }
                }
                if let summary = meta["summary"], !summary.isNull {
                    RawJSONDisclosure(title: "摘要（summary）", value: summary)
                }
                if let body = report["body"], !body.isNull {
                    RawJSONDisclosure(title: "身体姿态报告（body）", value: body)
                }
                if let suspects = report["suspects"]?.arrayValue, !suspects.isEmpty {
                    Text("先查哪").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(Array(suspects.enumerated()), id: \.offset) { index, s in
                        let o = s.objectValue ?? [:]
                        Text("\(index + 1). \(o.text("label") ?? "—") \(o.text("id") ?? "")：\((o["why"]?.arrayValue ?? []).compactMap(\.stringValue).joined(separator: "；"))")
                            .font(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let joints = report["joints"]?.arrayValue, !joints.isEmpty {
                    RawJSONDisclosure(title: "15 个关节逐项（joints）", value: .array(joints))
                }
                if let pairs = report["pairs"]?.arrayValue, !pairs.isEmpty {
                    RawJSONDisclosure(title: "左右对比（pairs）", value: .array(pairs))
                }
                RawJSONDisclosure(title: "完整报告 JSON（含步态 / 对比 / 落点）", value: .object(open))
                Divider()
                Text("人工落点与备注").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    LabeledTextField(label: "往前 cm", text: $editFwd, placeholder: "负数=往后", keyboard: .numbersAndPunctuation)
                    LabeledTextField(label: "往左 cm", text: $editLeft, placeholder: "负数=往右", keyboard: .numbersAndPunctuation)
                }
                LabeledTextField(label: "备注", text: $editNote, placeholder: "最多 80 字")
                HStack(spacing: 8) {
                    ActionButton(title: meta.flag("keep") ? "取消留着" : "留着", systemImage: "star.fill", tint: .orange,
                                 busy: busyKey == "keep", disabled: busyKey != nil) {
                        Task { await editRecord(keep: !meta.flag("keep")); }
                    }
                    ActionButton(title: "保存落点 / 备注", systemImage: "square.and.arrow.down.fill", tint: .green,
                                 busy: busyKey == "edit", disabled: busyKey != nil) {
                        Task { await editRecord(keep: nil) }
                    }
                }
                HStack(spacing: 8) {
                    ActionButton(title: "导出原始数据", systemImage: "square.and.arrow.up.fill", tint: .blue,
                                 busy: busyKey == "export", disabled: busyKey != nil) {
                        Task { await exportRecord(meta.text("id") ?? "") }
                    }
                    ActionButton(title: "删除这一段", systemImage: "trash.fill", tint: .red, prominent: true,
                                 busy: busyKey == "delete", disabled: busyKey != nil) {
                        Task { await deleteRecord(meta.text("id") ?? "") }
                    }
                }
            }
            .onAppear { fillEditFields(meta) }
        }
    }

    private var recordsCard: some View {
        StudioCard("记录", systemImage: "list.bullet.rectangle") {
            if records.isEmpty {
                EmptyHint(text: "还没有体检记录。先录一段「站着不动」试试。", systemImage: "record.circle")
            } else {
                ForEach(Array(records.enumerated()), id: \.offset) { _, r in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(r.text("label") ?? "记录").font(.subheadline.weight(.semibold))
                                if r.flag("keep") { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.orange) }
                            }
                            Text("\(timeText(r.num("at"))) · \(Format.fixed(r.num("seconds") ?? 0, 1, unit: " 秒"))")
                                .font(.footnote).foregroundStyle(.secondary)
                            if let summary = r["summary"]?.objectValue, !summary.isEmpty {
                                Text(summaryText(summary)).font(.footnote).lineLimit(3)
                            }
                        }
                        Spacer(minLength: 4)
                        Button("看") {
                            Task { await showRecord(r.text("id") ?? "") }
                        }
                        .buttonStyle(SoftActionButtonStyle(tint: .blue))
                        .disabled(busyKey != nil)
                    }
                    if r.text("id") != nil { Divider() }
                }
            }
        }
    }

    // MARK: - 操作

    private func load() async {
        let r = await client.cmd("check.op", ["op": "view"], timeout: 10)
        if r.ok, let data = r.data?.objectValue {
            view = data
            recording = data["recording"]?.objectValue
        } else {
            message = "读不到体检数据：\(r.message)"
            messageOK = false
        }
    }

    private func pollStatus() async {
        let r = await client.cmd("check.op", ["op": "status"], timeout: 5)
        guard r.ok, let data = r.data?.objectValue else { return }
        if let rec = data["recording"]?.objectValue {
            recording = rec
        } else if recording != nil {
            recording = nil
            await load()
            if let first = records.first, let id = first.text("id") {
                await showRecord(id)
            }
        }
    }

    private func startAction(_ action: String) {
        guard busyKey == nil else { return }
        busyKey = "start-\(action)"
        message = nil
        Task {
            let r = await client.cmd("check.op", ["op": "start", "action": .string(action)], timeout: 10)
            busyKey = nil
            if r.ok {
                recording = r.data?["recording"]?.objectValue ?? r.data?.objectValue
                messageOK = true
                message = "已开始录「\(r.data?["recording"]?.objectValue?.text("label") ?? actionLabel(action))」"
            } else {
                messageOK = false
                message = "没开始录：\(r.message)"
                client.notifyResult(r)
            }
        }
    }

    private func stopRecording(discard: Bool) async {
        guard busyKey == nil else { return }
        busyKey = discard ? "stop-discard" : "stop-save"
        message = nil
        let r = await client.cmd("check.op", ["op": "stop", "discard": .bool(discard)], timeout: 35)
        busyKey = nil
        recording = nil
        if r.ok {
            messageOK = true
            if let saved = r.data?["saved"]?.boolValue, !saved {
                message = "这一段没存：\(r.data?["why"]?.stringValue ?? "后端未说明")"
                messageOK = discard
            } else {
                message = discard ? "这一段已丢掉" : "这一段已保存"
            }
            if let id = r.data?["id"]?.stringValue { await showRecord(id) }
        } else {
            messageOK = false
            message = "结束没成：\(r.message)"
        }
        await load()
    }

    private func startFixedDrive() {
        guard busyKey == nil else { return }
        let pct = Double(drivePct) ?? 70
        let secs = Double(driveSeconds) ?? 4
        busyKey = "drive-start"
        message = nil
        Task {
            let r = await client.cmd("check.op", [
                "op": "drive_start", "action": .string(driveAction),
                "pct": .number(pct), "seconds": .number(secs)
            ], timeout: 15)
            busyKey = nil
            if r.ok {
                recording = r.data?["recording"]?.objectValue ?? r.data?.objectValue
                messageOK = true
                message = "按固定指令开始走，页面会保持心跳；可随时点停。"
            } else {
                messageOK = false
                message = "没开始走：\(r.message)"
                client.notifyResult(r)
            }
        }
    }

    private func showRecord(_ id: String) async {
        guard !id.isEmpty else { return }
        let r = await client.cmd("check.op", ["op": "get", "id": .string(id)], timeout: 20)
        if r.ok, let data = r.data?.objectValue {
            openRecord = data
            fillEditFields(data.dict("meta"))
        } else {
            messageOK = false
            message = "打不开记录：\(r.message)"
        }
    }

    private func fillEditFields(_ meta: [String: JSONValue]) {
        let landing = meta.dict("landing")
        editFwd = landing.num("fwd_cm").map { Format.number($0, digits: 1) } ?? ""
        editLeft = landing.num("left_cm").map { Format.number($0, digits: 1) } ?? ""
        editNote = meta.text("note") ?? ""
    }

    private func editRecord(keep: Bool?) async {
        guard let meta = openRecord?.dict("meta"), let id = meta.text("id") else { return }
        guard busyKey == nil else { return }
        busyKey = keep == nil ? "edit" : "keep"
        var args: [String: JSONValue] = ["op": "edit", "id": .string(id), "note": .string(editNote)]
        args["fwd_cm"] = numberField(editFwd)
        args["left_cm"] = numberField(editLeft)
        if let keep { args["keep"] = .bool(keep) }
        let r = await client.cmd("check.op", args, timeout: 20)
        busyKey = nil
        if r.ok {
            messageOK = true
            message = "记录已更新"
            await load()
            await showRecord(id)
        } else {
            messageOK = false
            message = "更新没成：\(r.message)"
            client.notifyResult(r)
        }
    }

    private func exportRecord(_ id: String) async {
        guard !id.isEmpty, busyKey == nil else { return }
        busyKey = "export"
        let r = await client.cmd("check.op", ["op": "export", "id": .string(id)], timeout: 20)
        busyKey = nil
        if r.ok {
            messageOK = true
            message = "已导出：\(r.data?["name"]?.stringValue ?? "原始数据")（完整 JSON 见下方）"
            openRecord = mergeExport(r.data, into: openRecord)
            client.notify("已导出原始数据，可复制下方 JSON")
        } else {
            messageOK = false
            message = "导出没成：\(r.message)"
            client.notifyResult(r)
        }
    }

    private func mergeExport(_ data: JSONValue?, into open: [String: JSONValue]?) -> [String: JSONValue]? {
        guard var open else { return nil }
        if let data { open["export"] = data }
        return open
    }

    private func deleteRecord(_ id: String) async {
        guard !id.isEmpty, busyKey == nil else { return }
        busyKey = "delete"
        let r = await client.cmd("check.op", ["op": "delete", "id": .string(id)], timeout: 15)
        busyKey = nil
        if r.ok {
            openRecord = nil
            messageOK = true
            message = "已删除"
            await load()
        } else {
            messageOK = false
            message = "删除没成：\(r.message)"
            client.notifyResult(r)
        }
    }

    private func run(_ key: String, _ work: @escaping () async -> CommandResult) {
        guard busyKey == nil else { return }
        busyKey = key
        Task {
            let r = await work()
            busyKey = nil
            if !r.ok { messageOK = false; message = "操作没成：\(r.message)" }
            client.notifyResult(r)
        }
    }

    // MARK: - 格式化

    private func boolText(_ v: Bool?) -> String {
        guard let v else { return "—" }
        return v ? "是" : "否"
    }

    private func numberField(_ s: String) -> JSONValue {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let n = Double(t) else { return .null }
        return .number(n)
    }

    private func numberRange(_ value: JSONValue?) -> ClosedRange<Double>? {
        guard let arr = value?.arrayValue, arr.count >= 2,
              let lo = arr[0].doubleValue, let hi = arr[1].doubleValue, lo <= hi else { return nil }
        return lo...hi
    }

    private func actionLabel(_ key: String) -> String {
        actions.first(where: { $0.text("key") == key })?.text("label") ?? key
    }

    private func timeText(_ at: Double?) -> String {
        guard let at else { return "—" }
        return Format.time(at)
    }

    private func summaryText(_ s: [String: JSONValue]) -> String {
        if let ref = s.dict("ref") as [String: JSONValue]?, !ref.isEmpty {
            if ref.flag("ok") {
                let kind = ref.text("kind") ?? ""
                let back = Format.fixed(ref.num("back") ?? 0, 1, unit: "°")
                let right = ref.num("right").map { Format.fixed($0, 1, unit: "°") } ?? ""
                let yaw = ref.num("yaw").map { Format.fixed($0, 1, unit: "°") } ?? ""
                return "对背板（\(kind)）：前后 \(back) 左右 \(right) 转向 \(yaw)"
            }
            return "对背板基准：这一段不能用"
        }
        var parts: [String] = []
        if let pitch = s.num("pitch") { parts.append("前后 \(Format.fixed(pitch, 1, unit: "°"))") }
        if let roll = s.num("roll") { parts.append("左右 \(Format.fixed(roll, 1, unit: "°"))") }
        if let yaw = s.num("yaw") { parts.append("转向 \(Format.fixed(yaw, 1, unit: "°"))") }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }
}
