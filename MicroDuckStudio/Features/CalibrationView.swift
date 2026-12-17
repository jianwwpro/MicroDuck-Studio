import SwiftUI

/// 上手清单第 3 步：标定预览与「写进主程序」。写入会先让舵机卸力并重启主程序。
struct CalibrationView: View {
    @EnvironmentObject var client: StudioClient
    @State private var preview: JSONValue?
    @State private var previewAt: Date?
    @State private var busyKey: String?
    @State private var error: String?
    @State private var askCommit = false

    private var st: StudioState? { client.state }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .warn, text: L("写进主程序会先卸力并重启主程序，请先扶稳鸭子"))
                readinessCard
                previewCard
                commitCard
                progressCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            if let job = st?.commitJob { _ = job }
        }
        .confirmationDialog(L("确认写进主程序？"), isPresented: $askCommit, titleVisibility: .visible) {
            Button(L("扶稳了，开始写入并重启"), role: .destructive) { Task { await commit() } }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("鸭子会先全部卸力，主程序会重启约 20 秒。重启期间不要松手，除非发生危险请点右上角卸力。"))
        }
    }

    // MARK: - 准备情况

    private var readinessTrailing: AnyView {
        if let ready = st?.commitReady {
            return AnyView(Pill(text: ready ? L("可以写入") : L("还没准备好"), color: ready ? .green : .orange,
                                systemImage: ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"))
        }
        return AnyView(Pill(text: L("未知"), color: .secondary))
    }

    private var readinessCard: some View {
        StudioCard(L("写入准备情况"), systemImage: "checklist", trailing: AnyView(readinessTrailing)) {
            if let items = st?.commit["items"]?.arrayValue?.compactMap(\.objectValue), !items.isEmpty {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: item.flag("ok") ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(item.flag("ok") ? .green : .orange)
                            .font(.subheadline)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.text("label") ?? L("检查项")).font(.subheadline.weight(.medium))
                            if let txt = item.text("text"), !txt.isEmpty {
                                Text(txt).font(.footnote)
                            }
                        }
                    }
                    Divider()
                }
            }
            if let job = st?.commitJob {
                JSONFieldsView(object: job, title: L("正在进行的写入任务"))
            }
        }
    }

    // MARK: - 预览

    private var previewCard: some View {
        StudioCard(L("预览要写入什么"), systemImage: "doc.text.magnifyingglass") {
            ActionButton(title: L("预览要写什么"), systemImage: "eye.fill", tint: .blue, prominent: true,
                         busy: busyKey == "preview", disabled: busyKey != nil) {
                Task { await reloadPreview() }
            }
            if let error { InlineMessage(text: error) }
            if let preview {
                if let obj = preview.objectValue, !obj.isEmpty {
                    JSONFieldsView(object: obj, title: L("预览结果"))
                } else {
                    Text(preview.prettyDescription).font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private var commitCard: some View {
        StudioCard(L("写进主程序"), systemImage: "square.and.arrow.down.on.square.fill") {
            if st?.commitReady == false {
                Banner(kind: .warn, text: L("准备项未满足，后端可能拒绝写入"))
            }
            ActionButton(title: L("写进主程序（卸力并重启）"), systemImage: "exclamationmark.arrow.triangle.2.circlepath",
                         tint: .red, prominent: true, busy: busyKey == "commit", disabled: busyKey != nil) {
                askCommit = true
            }
        }
    }

    // MARK: - 进度

    @ViewBuilder
    private var progressCard: some View {
        if let p = client.commitProgress {
            StudioCard(L("写入进度"), systemImage: p.isFinished ? (p.ok == true ? "checkmark.seal.fill" : "xmark.octagon.fill") : "arrow.triangle.2.circlepath") {
                HStack(spacing: 8) {
                    if !p.isFinished { ProgressView().controlSize(.small) }
                    Text(p.title).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(p.at.formatted(date: .omitted, time: .standard)).font(.caption2).foregroundStyle(.secondary)
                }
                if !p.msg.isEmpty {
                    Text(p.msg).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let reason = p.reason, !reason.isEmpty {
                    InlineMessage(text: reason)
                }
                if !p.detail.isEmpty {
                    JSONFieldsView(object: p.detail)
                }
                RawJSONDisclosure(title: L("完整 commit 事件"), value: .object([
                    "phase": .string(p.phase),
                    "msg": .string(p.msg),
                    "ok": p.ok.map { .bool($0) } ?? .null,
                    "reason": p.reason.map { .string($0) } ?? .null,
                    "detail": .object(p.detail)
                ]))
            }
        }
    }

    // MARK: - 操作

    private func reloadPreview() async {
        guard busyKey == nil else { return }
        busyKey = "preview"
        error = nil
        let result = await client.cmd("calib.op", ["op": "preview"], timeout: 30)
        busyKey = nil
        if result.ok {
            preview = result.data ?? result.raw
            previewAt = Date()
            client.notify(L("预览已更新"))
        } else {
            error = result.message
            client.notify(L("预览没成功：%@", String(describing: result.message)))
        }
    }

    private func commit() async {
        guard busyKey == nil else { return }
        busyKey = "commit"
        error = nil
        let result = await client.cmd("calib.op", ["op": "commit"], timeout: 20)
        busyKey = nil
        if result.ok {
            client.notify(L("已开始写入，主程序将重启，请扶稳鸭子"))
        } else {
            error = result.message
            client.notify(L("没开始写入：%@", String(describing: result.message)))
        }
    }
}
