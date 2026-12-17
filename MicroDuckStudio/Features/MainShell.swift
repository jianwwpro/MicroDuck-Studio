import SwiftUI

/// 主导航：总览 / 手柄 / 舵机 / 动作 / 更多。
struct MainShell: View {
    @EnvironmentObject var client: StudioClient
    @State private var tab = 0
    @State private var previousTab = 0

    var body: some View {
        ZStack {
            TabView(selection: $tab) {
                NavigationStack {
                    DashboardView(selectedTab: $tab)
                        .studioScreen(L("总览"))
                }
                .tabItem { Label(L("总览"), systemImage: "house.fill") }
                .tag(0)

                NavigationStack {
                    GamepadView()
                        .studioScreen(L("手柄"))
                }
                .tabItem { Label(L("手柄"), systemImage: "gamecontroller.fill") }
                .tag(1)

                NavigationStack {
                    ServosView()
                        .studioScreen(L("舵机"))
                }
                .tabItem { Label(L("舵机"), systemImage: "slider.horizontal.3") }
                .tag(2)

                NavigationStack {
                    ActionsView()
                        .studioScreen(L("动作"))
                }
                .tabItem { Label(L("动作"), systemImage: "figure.play") }
                .tag(3)

                NavigationStack {
                    MoreView()
                        .studioScreen(L("更多"))
                }
                .tabItem { Label(L("更多"), systemImage: "ellipsis.circle.fill") }
                .tag(4)
            }
            .tint(.blue)
            .onChange(of: tab) { oldValue, newValue in
                previousTab = oldValue
                updateRoute(newValue)
            }
            .onAppear { updateRoute(tab) }
            .safeAreaInset(edge: .top, spacing: 0) {
                if client.demoMode {
                    demoBanner
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = client.toast {
                ToastBanner(text: toast) { client.dismissToast() }
                    .padding(.bottom, 68)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: client.toast)
    }

    private func updateRoute(_ tab: Int) {
        let routes = ["/", "/pad", "/servos", "/actions", "/settings"]
        guard routes.indices.contains(tab) else { return }
        client.setRoute(routes[tab])
    }
}

extension MainShell {
    private var demoBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").font(.caption.weight(.bold))
            VStack(alignment: .leading, spacing: 1) {
                Text(L("演示模式")).font(.caption.weight(.bold))
                Text(L("内置样例数据，不会连接或控制真实机器人"))
                    .font(.caption2).opacity(0.85)
            }
            Spacer(minLength: 4)
            Button(L("退出演示")) { client.exitDemoMode() }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.white.opacity(0.20), in: Capsule())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(Color.orange.opacity(0.92))
        .accessibilityElement(children: .combine)
    }

    /// 供子页面切到某个 Tab（例如上手清单的「去做」跳到舵机页）。
    static func route(forTab tab: Int) -> String {
        ["/", "/pad", "/servos", "/actions", "/settings"][min(max(tab, 0), 4)]
    }
}
