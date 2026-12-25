// Coffre/App/CoffreApp.swift
import SwiftUI

@main
struct CoffreApp: App {
    @StateObject private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
                .onAppear { app.start() }
                .onChange(of: scenePhase) { _, phase in app.scenePhaseChanged(to: phase) }
        }
    }
}

struct RootView: View {
    @ObservedObject var app: AppModel

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch app.screen {
            case .loading:
                EmptyView()
            case .locked:
                LockView(lock: app.lock, onCancel: nil)
            case .open:
                HomeView(app: app)
                    .transition(.opacity)
            case .unavailable(let reason):
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.lock.fill").font(.system(size: 44)).foregroundStyle(Theme.accent)
                    Text(reason).multilineTextAlignment(.center).foregroundStyle(Theme.text)
                    Button("Réessayer") { app.refresh() }.foregroundStyle(Theme.accent)
                }
                .padding(32)
            }
        }
    }
}
