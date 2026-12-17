import SwiftUI
import UIKit

@main
struct MicroDuckStudioApp: App {
    @StateObject private var client = StudioClient()
    @StateObject private var language = AppLanguage.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(client)
                .environmentObject(language)
                .onChange(of: scenePhase) { _, phase in
                    client.setAppVisible(phase == .active)
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var client: StudioClient
    @EnvironmentObject var language: AppLanguage
    @State private var didInitialBackfill = false

    var body: some View {
        Group {
            if !client.bootstrapped {
                splash
            } else if client.session == nil {
                LoginView()
            } else {
                MainShell()
            }
        }
        .task {
            await client.bootstrap()
            if client.session != nil { await backfillOnce() }
        }
        .onChange(of: client.connection) { _, newValue in
            if newValue == .open {
                Task { await backfillOnce() }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: client.bootstrapped)
        .animation(.easeInOut(duration: 0.2), value: client.session != nil)
        .id(language.effectiveCode)
    }

    private func backfillOnce() async {
        guard !didInitialBackfill else { return }
        didInitialBackfill = true
        await client.backfillLogs()
    }

    private var splash: some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "bird.fill")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(.yellow, .orange)
                Text("MicroDuck Studio").font(.title2.weight(.bold))
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(client.connection.label).font(.footnote).foregroundStyle(.secondary)
                }
                if let error = client.lastError {
                    Text(error).font(.caption).foregroundStyle(.red).multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
            }
        }
    }
}
