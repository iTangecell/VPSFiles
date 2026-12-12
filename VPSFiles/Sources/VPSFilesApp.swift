import SwiftUI

@main
struct VPSFilesApp: App {
    @StateObject private var store = ServerStore()
    @StateObject private var session = SSHSession()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(session)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var session: SSHSession

    var body: some View {
        ZStack {
            if session.profile != nil {
                ServerHomeView()
                    .transition(.opacity)
            } else {
                ServerListView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: session.profile?.id)
    }
}
