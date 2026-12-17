import SwiftUI

/// 「更多」页：进入 Studio 的其余全部功能与设置。
struct MoreView: View {
    @EnvironmentObject var client: StudioClient
    @State private var showLogoutConfirm = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let st = client.state {
                    summary(st)
                }
                if client.hasPassword == false && !client.demoMode {
                    Banner(kind: .warn, text: "尚未设置网页登录密码",
                           detail: "设置后才能使用 SSH 等远程功能。")
                }
                section("校准与调试", [
                    .init(title: "标定 / 写进主程序", subtitle: "预览要写入的标定，扶稳后重启主程序生效", icon: "wrench.and.screwdriver.fill", tint: .orange, destination: AnyView(CalibrationView())),
                    .init(title: "IMU 安装方向", subtitle: "实时姿态、核对、导入方向、选择 IMU 类型与重做会话", icon: "gyroscope", tint: .purple, destination: AnyView(ImuView())),
                    .init(title: "走路体检", subtitle: "录一段动作、查看报告、固定指令走、对比记录", icon: "figure.walk.motion", tint: .green, destination: AnyView(CheckView())),
                    .init(title: "调参", subtitle: "只读查看当前调参状态与运行指标，保存鸭子重量", icon: "dial.medium.fill", tint: .teal, destination: AnyView(TuneView())),
                ])
                section("动作与玩法", [
                    .init(title: "模型库", subtitle: "模型槽位与导入包管理、选择、绑定、动作装上/卸下", icon: "cube.transparent.fill", tint: .indigo, destination: AnyView(ModelsView())),
                    .init(title: "玩法", subtitle: "追激光、跟随、自主、合唱、小习惯与配套开关", icon: "sparkles.rectangle.stack.fill", tint: .pink, destination: AnyView(PlayView())),
                    .init(title: "手柄按键", subtitle: "按键测试、保存 / 恢复默认手柄映射", icon: "gamecontroller.fill", tint: .blue, destination: AnyView(PadKeysView())),
                    .init(title: "传感器", subtitle: "摄像头与 ToF 状态、开关、ToF 8×8 距离网格", icon: "camera.metering.center.weighted", tint: .cyan, destination: AnyView(SensorsView())),
                ])
                section("网络与系统", systemEntries)
                section("诊断与设置", [
                    .init(title: "日志与诊断", subtitle: "实时日志筛选、导出诊断包与鸭子档案", icon: "doc.text.magnifyingglass", tint: .brown, destination: AnyView(LogsDiagnosticsView())),
                    .init(title: "服务器与安全", subtitle: "服务器地址、网页登录密码、退出登录与已知限制", icon: "lock.shield.fill", tint: .red, destination: AnyView(ServerSettingsView())),
                ])
                versionCard
                logoutButton
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .confirmationDialog(client.demoMode ? "退出演示模式？" : "退出登录？",
                            isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button(client.demoMode ? "退出演示" : "退出登录", role: .destructive) {
                Task { await client.logout() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(client.demoMode
                 ? "将退出演示模式并返回登录页。"
                 : "只退出当前手机的网页会话，不会停止鸭子，也不会修改任何设置。")
        }
    }

    private var logoutButton: some View {
        Button {
            showLogoutConfirm = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                Text(client.demoMode ? "退出演示模式" : "退出登录")
            }
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.red.opacity(0.25)))
        }
        .buttonStyle(.plain)
        .disabled(!client.demoMode && client.session == nil)
    }

    private struct Entry: Identifiable {
        let id = UUID()
        let title: String
        let subtitle: String
        let icon: String
        let tint: Color
        let destination: AnyView
    }

    /// 演示模式不提供 AI 与语音功能：入口直接不显示，避免审核员在无硬件演示中看到 AI/TTS/语音蓝牙。
    private var systemEntries: [Entry] {
        var entries: [Entry] = [
            .init(title: "配网", subtitle: "扫描 WiFi、连接 / 忘记网络、开关鸭子热点", icon: "wifi.router.fill", tint: .blue, destination: AnyView(NetworkView())),
            .init(title: "软件更新", subtitle: "检查、下载、安装、校验、回退与离线包上传", icon: "arrow.triangle.2.circlepath.circle.fill", tint: .green, destination: AnyView(UpdatesView()))
        ]
        if !client.demoMode {
            entries.append(.init(title: "AI 与语音", subtitle: "AI 连接 / 文字试聊、麦克风与语音蓝牙（语音链路部分实现）", icon: "brain.head.profile", tint: .purple, destination: AnyView(AISettingsView())))
        }
        entries.append(.init(title: "SSH 远程登录", subtitle: "系统登录密码、公钥登记与连接说明", icon: "terminal.fill", tint: .black, destination: AnyView(SshView())))
        entries.append(.init(title: "电池", subtitle: "电量估算型号、提醒线、校准与当前电压", icon: "battery.75percent", tint: .green, destination: AnyView(BatteryView())))
        return entries
    }

    private func summary(_ st: StudioState) -> some View {
        StudioCard("鸭子概况", systemImage: "bird.fill") {
            InfoRow(label: "设备", value: st.duckLabel ?? "—", systemImage: "bird")
            InfoRow(label: "姿势", value: st.posture.label, systemImage: st.posture.symbol, tint: st.posture.tint)
            InfoRow(label: "主程序", value: st.build.isEmpty ? "—" : st.build, systemImage: "shippingbox")
            InfoRow(label: "软件更新", value: st.update.str("available", default: st.update.flag("available") ? "有可用更新" : "未检查"), systemImage: "arrow.down.circle")
        }
    }

    private func section(_ title: String, _ entries: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: title)
            ForEach(entries) { entry in
                NavigationLink {
                    entry.destination
                } label: {
                    NavRow(title: entry.title, subtitle: "", systemImage: entry.icon, tint: entry.tint)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var versionCard: some View {
        StudioCard("关于", systemImage: "info.circle") {
            InfoRow(label: "服务器", value: client.serverURLString, systemImage: "network")
            InfoRow(label: "Studio 版本", value: client.serverVersion.isEmpty ? "—" : client.serverVersion, systemImage: "shippingbox")
        }
    }
}
