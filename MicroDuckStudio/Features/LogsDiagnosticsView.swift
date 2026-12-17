import SwiftUI
import UIKit

/// 日志与诊断：实时日志筛选 / 暂停 / 清空本地，导出官方诊断包 ZIP 与鸭子档案 JSON。
struct LogsDiagnosticsView: View {
    @EnvironmentObject var client: StudioClient
    @State private var search = ""
    @State private var level = "all"
    @State private var category = "all"
    @State private var paused = false
    @State private var loadingLogs = false
    @State private var diagBusy = false
    @State private var profileBusy = false
    @State private var diagError: String?
    @State private var profileError: String?
    @State private var diagFile: TempExport?
    @State private var profileFile: TempExport?
    @State private var message: String?

    private struct TempExport: Identifiable {
        let id = UUID()
        let url: URL
        let name: String
        let bytes: Int
    }

    private var categories: [String] {
        Array(Set(client.logs.map(\.cat).filter { !$0.isEmpty })).sorted()
    }

    private var filtered: [LogEntry] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return client.logs.filter { entry in
            if level != "all" {
                let lv = entry.level.lowercased()
                if level == "error" { if !(lv == "error" || lv == "err") { return false } }
                else if level == "warn" { if !(lv == "warn" || lv == "warning") { return false } }
                else if lv != level { return false }
            }
            if category != "all", entry.cat != category { return false }
            if q.isEmpty { return true }
            return entry.line.lowercased().contains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Banner(kind: .info, text: L("诊断包与日志可能包含网络与配置信息，请只分享给可信对象"))
                infoCard
                logsCard
                exportCard
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear { client.setDiagnosticsVisible(true) }
        .onDisappear { client.setDiagnosticsVisible(false) }
        .task { await client.backfillLogs() }
    }

    // MARK: - 系统信息

    private var infoCard: some View {
        StudioCard(L("当前状态"), systemImage: "info.circle.fill") {
            InfoRow(label: L("服务器"), value: client.serverURLString, systemImage: "network", monospaced: true)
            InfoRow(label: L("连接"), value: client.connection.label, systemImage: "wifi")
            InfoRow(label: L("Studio 版本"), value: client.serverVersion.isEmpty ? "—" : client.serverVersion, systemImage: "shippingbox", monospaced: true)
            if let st = client.state {
                InfoRow(label: L("主程序 build"), value: st.build.isEmpty ? "—" : st.build, systemImage: "cpu", monospaced: true)
                InfoRow(label: L("设备"), value: st.duckLabel ?? "—", systemImage: "bird")
                InfoRow(label: L("姿势"), value: st.posture.label, systemImage: st.posture.symbol)
                InfoRow(label: L("日志条数"), value: L("%@ 条（最多保留 800 条）", String(describing: client.logs.count)), systemImage: "doc.text")
            } else if !client.connection.isOpen {
                EmptyHint(text: L("还没收到状态快照"), systemImage: "wifi.slash")
            }
            if let err = client.lastError, !err.isEmpty { InlineMessage(text: err) }
        }
    }

    // MARK: - 日志

    private var logsCard: some View {
        StudioCard(L("实时日志"), systemImage: "doc.text.magnifyingglass", trailing: AnyView(
            HStack(spacing: 8) {
                if loadingLogs { ProgressView().controlSize(.small) }
                Button(L("刷新")) { Task { await reloadLogs() } }
                    .font(.caption.weight(.semibold))
                    .disabled(loadingLogs)
            }
        )) {
            LabeledTextField(label: L("搜索日志（消息 / 分类 / 原始文本）"), text: $search, placeholder: L("输入关键字过滤"))
            VStack(alignment: .leading, spacing: 5) {
                Text(L("级别")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Picker(L("级别"), selection: $level) {
                    Text(L("全部")).tag("all")
                    Text(L("错误")).tag("error")
                    Text(L("警告")).tag("warn")
                    Text(L("信息")).tag("info")
                }
                .pickerStyle(.segmented)
            }
            HStack(spacing: 8) {
                Picker(L("分类"), selection: $category) {
                    Text(L("全部分类")).tag("all")
                    ForEach(categories, id: \.self) { cat in
                        Text(cat).tag(cat)
                    }
                }
                .pickerStyle(.menu)
                if !category.isEmpty, category != "all" {
                    Button(L("清除")) { category = "all" }
                        .font(.caption.weight(.semibold))
                }
                Spacer()
                Text(L("%@ / %@ 条", String(describing: filtered.count), String(describing: client.logs.count)))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ActionButton(title: paused ? L("继续自动滚动") : L("暂停自动滚动"),
                             systemImage: paused ? "play.fill" : "pause.fill",
                             tint: paused ? .green : .orange, disabled: false) {
                    paused.toggle()
                }
                ActionButton(title: L("清空本地日志"), systemImage: "trash", tint: .red,
                             disabled: client.logs.isEmpty) {
                    client.clearLogs()
                    message = L("已清空本机显示的日志（不影响鸭子上保存的日志）")
                }
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
            if client.logs.isEmpty {
                Text(L("暂无日志")).foregroundStyle(.secondary)
            } else if filtered.isEmpty {
                Text(L("没有符合筛选条件的日志")).foregroundStyle(.secondary)
            } else {
                logsList
                Button {
                    UIPasteboard.general.string = filtered.map(\.line).joined(separator: "\n")
                    message = L("已复制 %@ 条日志", String(describing: filtered.count))
                } label: {
                    Label(L("复制筛选后的日志"), systemImage: "doc.on.doc")
                }
                .buttonStyle(SoftActionButtonStyle(tint: .blue))
            }
        }
    }

    private var logsList: some View {
        let items = filtered
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(items) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(entry.level.uppercased())
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(entry.levelColor)
                                if !entry.cat.isEmpty {
                                    Text(entry.cat).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Text(entry.time).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
                            }
                            Text(entry.msg).font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                            if let hint = entry.hint, !hint.isEmpty {
                                Text(hint).font(.footnote).foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .id(entry.id)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.vertical, 2)
            }
            .frame(minHeight: 180, maxHeight: 420)
            .onChange(of: client.logs.count) { _, _ in
                guard !paused, let last = filtered.last else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            .onChange(of: paused) { _, isPaused in
                if !isPaused, let last = filtered.last {
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    // MARK: - 导出

    private var exportCard: some View {
        StudioCard(L("导出诊断"), systemImage: "square.and.arrow.up.fill") {
            if let err = diagError { InlineMessage(text: err) }
            HStack(spacing: 8) {
                ActionButton(title: diagBusy ? L("正在生成诊断包…") : L("导出诊断包（ZIP）"),
                             systemImage: "doc.zipper", tint: .blue, prominent: true,
                             busy: diagBusy, disabled: diagBusy || profileBusy || !client.connection.isOpen) {
                    Task { await downloadDiagnostics() }
                }
                if let file = diagFile {
                    ShareLink(item: file.url) {
                        Label(L("分享 ZIP"), systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).frame(minHeight: 40)
                            .foregroundStyle(.blue)
                            .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
            Divider()
            if let err = profileError { InlineMessage(text: err) }
            HStack(spacing: 8) {
                ActionButton(title: profileBusy ? L("正在导出档案…") : L("导出鸭子档案（JSON）"),
                             systemImage: "doc.text.fill", tint: .teal,
                             busy: profileBusy, disabled: diagBusy || profileBusy || !client.connection.isOpen) {
                    Task { await downloadProfile() }
                }
                if let file = profileFile {
                    ShareLink(item: file.url) {
                        Label(L("分享 JSON"), systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).frame(minHeight: 40)
                            .foregroundStyle(.teal)
                            .background(.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
    }

    // MARK: - 操作

    private func reloadLogs() async {
        guard !loadingLogs else { return }
        loadingLogs = true
        await client.backfillLogs()
        loadingLogs = false
    }

    private func downloadDiagnostics() async {
        guard !diagBusy else { return }
        diagBusy = true
        diagError = nil
        let result = await client.download("/api/diag", timeout: 120)
        diagBusy = false
        guard let data = result.data, !data.isEmpty else {
            diagError = result.error ?? L("诊断包导出失败")
            return
        }
        let stamp = timestamp()
        let name = cleanName(result.filename, fallback: "studio-diag-\(stamp).zip")
        if let exported = writeTemp(data, name: name) {
            diagFile = exported
        } else {
            diagError = L("无法写入临时文件")
        }
    }

    private func downloadProfile() async {
        guard !profileBusy else { return }
        profileBusy = true
        profileError = nil
        let result = await client.download("/api/profile", timeout: 60)
        profileBusy = false
        guard let data = result.data, !data.isEmpty else {
            profileError = result.error ?? L("鸭子档案导出失败")
            return
        }
        let stamp = timestamp()
        let name = cleanName(result.filename, fallback: "duck-profile-\(stamp).json")
        if let exported = writeTemp(data, name: name) {
            profileFile = exported
        } else {
            profileError = L("无法写入临时文件")
        }
    }

    private func writeTemp(_ data: Data, name: String) -> TempExport? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MicroDuckStudio-Exports", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            return TempExport(url: url, name: name, bytes: data.count)
        } catch {
            return nil
        }
    }

    private func cleanName(_ suggested: String?, fallback: String) -> String {
        let raw = (suggested?.isEmpty == false ? suggested! : fallback)
        let base = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:")).last ?? raw
        return base.isEmpty ? fallback : base
    }

    private func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    private func byteText(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
