import SwiftUI

/// 局域网扫描面板：在登录页和服务器设置页复用，发现同一 WiFi 下的 Studio 并填入地址。
struct LanScanPanel: View {
    let onPick: (DiscoveredStudio) -> Void
    @StateObject private var scanner = LANScanner()

    var body: some View {
        StudioCard(L("扫描局域网 Studio"), systemImage: "wifi.router", trailing: AnyView(
            Pill(text: scanner.scanning ? L("扫描中") : (scanner.found.isEmpty ? L("未开始") : L("发现 %@ 个", String(describing: scanner.found.count))),
                 color: scanner.scanning ? .orange : (scanner.found.isEmpty ? .secondary : .green))
        )) {
            HStack(spacing: 8) {
                ActionButton(title: scanner.scanning ? L("正在扫描…") : L("扫描当前局域网"), systemImage: "dot.radiowaves.left.and.right",
                             tint: .blue, busy: scanner.scanning, disabled: scanner.scanning) {
                    scanner.startScan()
                }
                if scanner.scanning {
                    ActionButton(title: L("停止"), systemImage: "stop.fill", tint: .orange) {
                        scanner.cancel()
                    }
                }
            }
            if scanner.scanning {
                ProgressView(value: Double(scanner.progress), total: Double(max(scanner.total, 1)))
            }
            if let error = scanner.error {
                InlineMessage(text: error, isError: true)
            }
            if !scanner.found.isEmpty {
                VStack(spacing: 8) {
                    ForEach(scanner.found) { studio in
                        Button {
                            onPick(studio)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "bird.fill")
                                    .foregroundStyle(.orange)
                                    .frame(width: 28, height: 28)
                                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(studio.endpoint).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    if !studio.suiteVersion.isEmpty {
                                        Text(studio.suiteVersion).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 4)
                                Text(L("使用"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.blue)
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(10)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else if scanner.completed && !scanner.scanning && scanner.error == nil && scanner.total > 0 {
                Text(L("没有发现 Studio"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onDisappear { scanner.cancel() }
    }
}
