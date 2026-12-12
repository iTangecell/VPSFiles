import SwiftUI

@main
struct VPSFilesApp: App {
    @StateObject private var store = ServerStore()
    @StateObject private var session = SSHSession()
    @StateObject private var lock = AppLock()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(session)
                .environmentObject(lock)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var session: SSHSession
    @EnvironmentObject private var lock: AppLock
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Group {
                if session.profile != nil {
                    ServerHomeView()
                        .transition(.opacity)
                } else {
                    ServerListView()
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: session.profile?.id)

            if lock.locked {
                LockScreen()
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: lock.locked)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                lock.lockIfEnabled()
            case .active:
                // Al volver a la app, revisa la conexión y reconecta si se cayó.
                Task { await session.checkConnection() }
            default:
                break
            }
        }
    }
}
