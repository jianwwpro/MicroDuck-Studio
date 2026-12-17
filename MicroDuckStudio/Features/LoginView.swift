import SwiftUI

/// 登录 / 服务器地址页。没设密码的鸭子（`/api/session` 直接成功）不会走到这里。
struct LoginView: View {
    @EnvironmentObject var client: StudioClient
    @State private var server = ""
    @State private var password = ""
    @State private var remember = true
    @State private var busy = false
    @State private var error: String?
    @State private var hint: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    StudioCard(L("没有连接真实鸭子？"), systemImage: "play.rectangle.on.rectangle.fill") {
                        ActionButton(title: L("进入演示模式（无需硬件）"), systemImage: "sparkles", tint: .orange, prominent: true) {
                            client.enterDemoMode()
                        }
                    }
                    StudioCard(L("Studio 地址"), systemImage: "wifi.router") {
                        LabeledTextField(label: L("服务器"), text: $server,
                                         placeholder: "http://10.42.0.1:8000", keyboard: .URL)
                        ActionButton(title: L("连接并检查会话"), systemImage: "arrow.clockwise", tint: .blue) {
                            Task { await checkServer() }
                        }
                    }
                    LanScanPanel { studio in
                        server = studio.address
                        Task { await checkServer() }
                    }
                    StudioCard(L("管理员登录"), systemImage: "lock.fill") {
                        LabeledTextField(label: L("网页登录密码"), text: $password,
                                         placeholder: L("输入在鸭子上设置的密码"), secure: true)
                        Toggle(L("记住登录（30 天）"), isOn: $remember)
                            .font(.subheadline)
                        ActionButton(title: L("登录"), systemImage: "person.crop.circle.badge.checkmark",
                                     tint: .blue, prominent: true, busy: busy) {
                            Task { await login() }
                        }
                        .disabled(password.isEmpty || busy)
                        if let error {
                            InlineMessage(text: error, isError: true)
                        }
                        if let hint {
                            InlineMessage(text: hint, isError: false)
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(L("连接 Studio"))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { server = client.serverURLString }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image("RobotDuckLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
            Text("MicroDuck Studio").font(.title3.weight(.bold))
        }
    }

    private func checkServer() async {
        error = nil
        hint = nil
        busy = true
        defer { busy = false }
        client.serverURLString = server
        await client.connectToServer()
        switch client.connection {
        case .open, .connecting:
            hint = L("会话有效，正在建立实时连接…")
        case .auth:
            error = client.lastError ?? L("需要管理员密码")
            hint = client.hasPassword ? L("这只鸭子已设登录密码，请输入后登录。") : nil
        default:
            error = client.lastError ?? L("无法连接 Studio")
        }
    }

    private func login() async {
        error = nil
        hint = nil
        busy = true
        defer { busy = false }
        client.serverURLString = server
        if let message = await client.login(password: password, remember: remember) {
            error = message
        } else {
            password = ""
        }
    }
}
