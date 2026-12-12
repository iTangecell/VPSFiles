import SwiftUI

struct ServerHomeView: View {
    @EnvironmentObject private var session: SSHSession
    @StateObject private var pty = PTYController()

    var body: some View {
        TabView {
            NavigationStack {
                FileBrowserView(path: session.startPath)
                    .navigationDestination(for: String.self) { path in
                        FileBrowserView(path: path)
                    }
            }
            .tabItem { Label("Archivos", systemImage: "folder.fill") }

            NavigationStack {
                CommandsView()
            }
            .tabItem { Label("Comandos", systemImage: "bolt.fill") }

            NavigationStack {
                TerminalTabView()
            }
            .tabItem { Label("Terminal", systemImage: "terminal.fill") }

            NavigationStack {
                SnippetsView()
            }
            .tabItem { Label("Portapapeles", systemImage: "doc.on.clipboard.fill") }
        }
        .overlay(alignment: .bottom) {
            if let transfer = session.transfer {
                TransferBanner(state: transfer)
                    .padding(.horizontal)
                    .padding(.bottom, 64)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: session.transfer)
        .environmentObject(pty)
        .onDisappear { pty.stop() }
    }
}

/// Botón con el nombre del servidor y las opciones de reconectar y desconectar.
struct ServerMenuButton: View {
    @EnvironmentObject private var session: SSHSession
    @State private var errorText: String?

    var body: some View {
        Menu {
            if let profile = session.profile {
                Text(profile.address)
            }
            Button {
                Task { await reconnect() }
            } label: {
                Label("Reconectar", systemImage: "arrow.clockwise")
            }
            .disabled(session.isReconnecting)
            Button(role: .destructive) {
                Task { await session.disconnect() }
            } label: {
                Label("Desconectar", systemImage: "power")
            }
        } label: {
            HStack(spacing: 6) {
                if session.isReconnecting {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle().fill(Color.green).frame(width: 8, height: 8)
                }
                Text(session.profile?.displayName ?? "")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
        }
        .alert("No se pudo reconectar",
               isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func reconnect() async {
        do {
            try await session.reconnect()
        } catch {
            errorText = errorMessage(error)
        }
    }
}

struct TransferBanner: View {
    let state: TransferState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "arrow.up.arrow.down.circle.fill")
                    .foregroundStyle(Theme.accent)
                Text(state.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("\(Int(state.progress * 100))%")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, max(0, state.progress)))
                .tint(Theme.accent)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
    }
}
