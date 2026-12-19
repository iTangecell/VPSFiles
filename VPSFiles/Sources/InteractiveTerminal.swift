import SwiftUI
import UIKit
import SwiftTerm
import Citadel
import NIOCore

// Este archivo importa SwiftTerm, que tiene sus propios tipos «TerminalView» y «Color».
// Por eso aquí se escribe SwiftTerm.TerminalView y no se usa Color de SwiftUI.

/// Mantiene viva la terminal interactiva (PTY) y conecta SwiftTerm con la sesión SSH.
@MainActor
final class PTYController: ObservableObject {
    enum State: Equatable {
        case idle
        case connecting
        case running
        case ended(String)
    }

    @Published private(set) var state: State = .idle

    private weak var terminalView: SwiftTerm.TerminalView?
    private var writer: TTYStdinWriter?
    private var outgoing: AsyncStream<[UInt8]>.Continuation?
    private var task: Task<Void, Never>?
    private var cols = 80
    private var rows = 24
    private var generation = 0

    func attach(_ view: SwiftTerm.TerminalView) {
        terminalView = view
        let terminal = view.getTerminal()
        if terminal.cols > 0 { cols = terminal.cols }
        if terminal.rows > 0 { rows = terminal.rows }
    }

    func startIfNeeded(session: SSHSession) {
        if case .idle = state {
            start(session: session)
        }
    }

    func restart(session: SSHSession) {
        stop()
        start(session: session)
    }

    func start(session: SSHSession) {
        task?.cancel()
        generation += 1
        let current = generation
        state = .connecting
        task = Task { [weak self] in
            var attempts = 0
            while !Task.isCancelled {
                // Si la conexión se cayó (por ejemplo, con la app en segundo plano), se reconecta primero.
                await session.checkConnection()
                let connectionBefore = session.connectionID
                let startCols = self?.cols ?? 80
                let startRows = self?.rows ?? 24
                do {
                    try await session.openShell(cols: startCols, rows: startRows) { inbound, outbound in
                        await self?.didOpen(outbound, generation: current)
                        for try await event in inbound {
                            switch event {
                            case .stdout(let buffer), .stderr(let buffer):
                                let bytes = Array(buffer.readableBytesView)
                                await self?.feed(bytes, generation: current)
                            default:
                                break
                            }
                        }
                    }
                    if Task.isCancelled { return }
                    // La terminal se cerró porque la conexión se reemplazó: se vuelve a abrir sola.
                    if session.isConnected && session.connectionID != connectionBefore && attempts < 3 {
                        attempts += 1
                        self?.notice("Conexión restablecida")
                        continue
                    }
                    self?.finish("La sesión de la terminal terminó.", generation: current)
                } catch {
                    if Task.isCancelled { return }
                    if session.isConnected && SSHSession.isConnectionLost(error) && attempts < 2 {
                        attempts += 1
                        self?.notice("Reconectando…")
                        try? await session.reconnect()
                        continue
                    }
                    self?.finish(errorMessage(error), generation: current)
                }
                return
            }
        }
    }

    func stop() {
        generation += 1
        task?.cancel()
        task = nil
        outgoing?.finish()
        outgoing = nil
        writer = nil
        state = .idle
    }

    func focus() {
        _ = terminalView?.becomeFirstResponder()
    }

    /// Teclas escritas por el usuario (vienen de SwiftTerm).
    func send(_ bytes: [UInt8]) {
        outgoing?.yield(bytes)
    }

    func sendText(_ text: String) {
        send(Array(text.utf8))
    }

    func resize(cols newCols: Int, rows newRows: Int) {
        guard newCols > 0, newRows > 0 else { return }
        cols = newCols
        rows = newRows
        guard let writer else { return }
        Task {
            try? await writer.changeSize(cols: newCols, rows: newRows, pixelWidth: 0, pixelHeight: 0)
        }
    }

    private func didOpen(_ outbound: TTYStdinWriter, generation: Int) {
        guard generation == self.generation else { return }
        writer = outbound
        state = .running

        // Una sola cola de envío para que las teclas lleguen en orden.
        let (stream, continuation) = AsyncStream<[UInt8]>.makeStream()
        outgoing = continuation
        Task {
            for await bytes in stream {
                try? await outbound.write(ByteBuffer(bytes: bytes))
            }
        }

        let currentCols = cols
        let currentRows = rows
        Task {
            try? await outbound.changeSize(cols: currentCols, rows: currentRows, pixelWidth: 0, pixelHeight: 0)
        }
        focus()
    }

    /// Escribe un aviso en gris dentro de la terminal.
    private func notice(_ text: String) {
        let message = "\r\n\u{1B}[90m[\(text)]\u{1B}[0m\r\n"
        terminalView?.feed(byteArray: Array(message.utf8)[...])
    }

    private func feed(_ bytes: [UInt8], generation: Int) {
        guard generation == self.generation else { return }
        terminalView?.feed(byteArray: bytes[...])
    }

    private func finish(_ message: String, generation: Int) {
        guard generation == self.generation else { return }
        outgoing?.finish()
        outgoing = nil
        writer = nil
        state = .ended(message)
    }
}

/// Recibe los eventos de SwiftTerm (teclas, cambio de tamaño, etc.).
final class TerminalBridge: TerminalViewDelegate {
    weak var controller: PTYController?

    init(controller: PTYController) {
        self.controller = controller
    }

    func sizeChanged(source: SwiftTerm.TerminalView, newCols: Int, newRows: Int) {
        let target = controller
        Task { @MainActor in
            target?.resize(cols: newCols, rows: newRows)
        }
    }

    func setTerminalTitle(source: SwiftTerm.TerminalView, title: String) {}

    func hostCurrentDirectoryUpdate(source: SwiftTerm.TerminalView, directory: String?) {}

    func send(source: SwiftTerm.TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Array(data)
        let target = controller
        Task { @MainActor in
            target?.send(bytes)
        }
    }

    func scrolled(source: SwiftTerm.TerminalView, position: Double) {}

    func requestOpenLink(source: SwiftTerm.TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link) else { return }
        Task { @MainActor in
            UIApplication.shared.open(url)
        }
    }

    func bell(source: SwiftTerm.TerminalView) {}

    func clipboardCopy(source: SwiftTerm.TerminalView, content: Data) {
        guard let text = String(data: content, encoding: .utf8) else { return }
        Task { @MainActor in
            UIPasteboard.general.string = text
        }
    }

    func iTermContent(source: SwiftTerm.TerminalView, content: ArraySlice<UInt8>) {}

    func rangeChanged(source: SwiftTerm.TerminalView, startY: Int, endY: Int) {}
}

/// La pantalla de terminal de SwiftTerm dentro de SwiftUI.
struct SwiftTermView: UIViewRepresentable {
    let controller: PTYController

    func makeCoordinator() -> TerminalBridge {
        TerminalBridge(controller: controller)
    }

    func makeUIView(context: Context) -> SwiftTerm.TerminalView {
        let view = SwiftTerm.TerminalView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        view.terminalDelegate = context.coordinator
        // SwiftTerm redibuja con fondo transparente; sin un fondo sólido, las letras viejas se quedan
        // encimadas al desplazarse (por ejemplo en `less`, `systemctl status` o al abrir el teclado).
        view.nativeBackgroundColor = UIColor.black
        view.nativeForegroundColor = UIColor(white: 0.9, alpha: 1)
        view.backgroundColor = UIColor.black
        view.isOpaque = true
        view.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        controller.attach(view)
        return view
    }

    func updateUIView(_ uiView: SwiftTerm.TerminalView, context: Context) {}
}
