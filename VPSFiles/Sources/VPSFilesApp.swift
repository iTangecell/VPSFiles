import SwiftUI

@main
struct VPSFilesApp: App {
    @StateObject private var service = SFTPService()

    var body: some Scene {
        WindowGroup {
            Group {
                if service.isConnected {
                    NavigationStack {
                        BrowserView(path: service.startPath)
                            .navigationDestination(for: String.self) { path in
                                BrowserView(path: path)
                            }
                    }
                } else {
                    ConnectView()
                }
            }
            .environmentObject(service)
        }
    }
}
