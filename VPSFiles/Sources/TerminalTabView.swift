import SwiftUI

/// Pestaña Terminal: modo interactivo (nano, htop…) o modo de comandos sueltos.
struct TerminalTabView: View {
    @AppStorage("terminalMode") private var mode = "interactive"

    var body: some View {
        Group {
            if mode == "interactive" {
                InteractiveTerminalScreen()
            } else {
                CommandTerminalView()
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Modo", selection: $mode) {
                    Text("Interactiva").tag("interactive")
                    Text("Comandos").tag("commands")
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
            }
        }
    }
}

struct InteractiveTerminalScreen: View {
    @EnvironmentObject private var session: SSHSession
    @EnvironmentObject private var pty: PTYController

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                SwiftTermView(controller: pty)
                stateOverlay
            }
            keyBar
        }
        .background(Color.black)
        .navigationTitle("Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { ServerMenuButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { pty.focus() } label: { Label("Mostrar teclado", systemImage: "keyboard") }
                    Button { pty.restart(session: session) } label: {
                        Label("Nueva sesión", systemImage: "arrow.clockwise")
                    }
                    Button(role: .destructive) { pty.stop() } label: {
                        Label("Cerrar terminal", systemImage: "xmark.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .onAppear { pty.startIfNeeded(session: session) }
    }

    @ViewBuilder
    private var stateOverlay: some View {
        switch pty.state {
        case .connecting:
            VStack(spacing: 10) {
                ProgressView().tint(Color.white)
                Text("Abriendo terminal…")
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.8))
            }
            .padding(20)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        case .ended(let message):
            VStack(spacing: 14) {
                Image(systemName: "terminal")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(message)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.white.opacity(0.9))
                Button {
                    pty.restart(session: session)
                } label: {
                    Label("Abrir nueva sesión", systemImage: "arrow.clockwise")
                        .font(.headline)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(22)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding()
        case .idle:
            Button {
                pty.start(session: session)
            } label: {
                Label("Abrir terminal", systemImage: "terminal.fill")
                    .font(.headline)
            }
            .buttonStyle(.borderedProminent)
        case .running:
            EmptyView()
        }
    }

    /// Atajos útiles para programas como nano o htop (además de la barra que trae el teclado).
    private var keyBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                key("Ctrl+C") { pty.send([0x03]) }
                key("Ctrl+X") { pty.send([0x18]) }
                key("Ctrl+O") { pty.send([0x0F]) }
                key("Ctrl+D") { pty.send([0x04]) }
                key("Ctrl+Z") { pty.send([0x1A]) }
                key("Esc") { pty.send([0x1B]) }
                key("Tab") { pty.send([0x09]) }
                key("q") { pty.sendText("q") }
                key("clear") { pty.sendText("clear\r") }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(Color(hex: 0x0B1026))
        .disabled(pty.state != .running)
        .opacity(pty.state == .running ? 1 : 0.5)
    }

    private func key(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.monospaced().weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .overlay(Capsule().stroke(Theme.accent.opacity(0.35), lineWidth: 1))
                .foregroundStyle(Color.white)
        }
        .buttonStyle(.plain)
    }
}
