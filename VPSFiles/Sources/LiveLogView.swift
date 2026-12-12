import SwiftUI
import UIKit

struct LogLine: Identifiable {
    let id: Int
    let text: String
}

struct LogPreset: Identifiable {
    let title: String
    let command: String
    let asRoot: Bool
    var id: String { title }

    static let all: [LogPreset] = [
        LogPreset(title: "Nginx · errores", command: "tail -n 200 -F /var/log/nginx/error.log", asRoot: true),
        LogPreset(title: "Nginx · accesos", command: "tail -n 200 -F /var/log/nginx/access.log", asRoot: true),
        LogPreset(title: "Apache · errores", command: "tail -n 200 -F /var/log/apache2/error.log", asRoot: true),
        LogPreset(title: "Sistema (journal)", command: "journalctl -f -n 200 --no-pager", asRoot: true),
        LogPreset(title: "Syslog", command: "tail -n 200 -F /var/log/syslog", asRoot: true),
        LogPreset(title: "Accesos SSH", command: "tail -n 200 -F /var/log/auth.log", asRoot: true),
        LogPreset(title: "PM2", command: "pm2 logs --lines 200 --raw", asRoot: false),
    ]
}

/// Muestra la salida de un comando que sigue corriendo (tail -f, journalctl -f, docker logs -f).
struct LiveLogView: View {
    @EnvironmentObject private var session: SSHSession

    @State private var command: String
    @State private var asRoot: Bool
    private let autoStart: Bool
    private let showsCloseButton: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var lines: [LogLine] = []
    @State private var partial = ""
    @State private var nextID = 0
    @State private var streamTask: Task<Void, Never>?
    @State private var running = false
    @State private var followTail = true
    @State private var filter = ""
    @State private var errorText: String?
    @State private var started = false

    private static let maxLines = 3000

    init(command: String = "", asRoot: Bool = true, autoStart: Bool = false, showsCloseButton: Bool = false) {
        _command = State(initialValue: command)
        _asRoot = State(initialValue: asRoot)
        self.autoStart = autoStart
        self.showsCloseButton = showsCloseButton
    }

    private var visibleLines: [LogLine] {
        guard !filter.isEmpty else { return lines }
        return lines.filter { $0.text.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        VStack(spacing: 0) {
            commandBar
            logArea
            statusBar
        }
        .background(Color(hex: 0x05070F))
        .navigationTitle("Logs en vivo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { logToolbar }
        .onAppear {
            if autoStart && !started {
                started = true
                start()
            }
        }
        .onDisappear { stop() }
        .alert("Error",
               isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    // MARK: Partes

    private var commandBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("tail -F /ruta/al/archivo.log", text: $command)
                    .font(.footnote.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { start() }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.07)))
                Button {
                    if running { stop() } else { start() }
                } label: {
                    Image(systemName: running ? "stop.circle.fill" : "play.circle.fill")
                        .font(.title)
                        .foregroundStyle(running ? Color.red : Color.green)
                }
                .disabled(!running && command.trimmed.isEmpty)
            }
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(.secondary)
                TextField("Filtrar líneas (ej. error)", text: $filter)
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Toggle(isOn: $asRoot) {
                    Text("Admin").font(.caption)
                }
                .toggleStyle(.button)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(Color(hex: 0x0B1026))
    }

    private var logArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if lines.isEmpty {
                        Text(running ? "Esperando datos…" : "Elige un log de la lista o escribe un comando y toca ▶.")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 20)
                    }
                    ForEach(visibleLines) { line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.caption2.monospaced())
                            .foregroundStyle(Self.color(for: line.text))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .onChange(of: lines.count) {
                guard followTail, let last = visibleLines.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(running ? Color.green : Color.gray)
                .frame(width: 8, height: 8)
            Text(running ? "En vivo" : "Detenido")
            Text("· \(lines.count) líneas")
            Spacer()
            Toggle(isOn: $followTail) {
                Label("Seguir", systemImage: "arrow.down.to.line")
            }
            .toggleStyle(.button)
            .controlSize(.small)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(hex: 0x0B1026))
    }

    @ToolbarContentBuilder
    private var logToolbar: some ToolbarContent {
        if showsCloseButton {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cerrar") { dismiss() }
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                ForEach(LogPreset.all) { preset in
                    Button(preset.title) {
                        command = preset.command
                        asRoot = preset.asRoot
                        start()
                    }
                }
            } label: {
                Image(systemName: "list.bullet.rectangle")
            }
            Menu {
                ShareLink(item: lines.map(\.text).joined(separator: "\n")) {
                    Label("Compartir log", systemImage: "square.and.arrow.up")
                }
                Button {
                    UIPasteboard.general.string = lines.map(\.text).joined(separator: "\n")
                } label: {
                    Label("Copiar todo", systemImage: "doc.on.doc")
                }
                Button(role: .destructive) {
                    lines.removeAll()
                    partial = ""
                } label: {
                    Label("Limpiar", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    // MARK: Lógica

    private func start() {
        let text = command.trimmed
        guard !text.isEmpty else { return }
        stop()
        lines.removeAll()
        partial = ""
        running = true
        let root = asRoot
        streamTask = Task {
            do {
                let stream = try await session.streamOutput(text, asRoot: root)
                for try await chunk in stream {
                    append(chunk)
                }
                flushPartial()
            } catch {
                if !Task.isCancelled {
                    errorText = errorMessage(error)
                }
            }
            running = false
        }
    }

    private func stop() {
        streamTask?.cancel()
        streamTask = nil
        running = false
    }

    private func append(_ chunk: String) {
        let combined = partial + chunk.replacingOccurrences(of: "\r", with: "")
        var parts = combined.components(separatedBy: "\n")
        partial = parts.removeLast()
        guard !parts.isEmpty else { return }
        var newLines: [LogLine] = []
        newLines.reserveCapacity(parts.count)
        for part in parts {
            nextID += 1
            newLines.append(LogLine(id: nextID, text: part))
        }
        lines.append(contentsOf: newLines)
        if lines.count > Self.maxLines {
            lines.removeFirst(lines.count - Self.maxLines)
        }
    }

    private func flushPartial() {
        guard !partial.isEmpty else { return }
        nextID += 1
        lines.append(LogLine(id: nextID, text: partial))
        partial = ""
    }

    private static func color(for text: String) -> Color {
        let lower = text.lowercased()
        if lower.contains("error") || lower.contains("fatal") || lower.contains("crit") || lower.contains("panic")
            || lower.contains("failed") || lower.contains("[emerg]") {
            return Color(hex: 0xF87171)
        }
        if lower.contains("warn") {
            return Color(hex: 0xFBBF24)
        }
        if lower.contains("accepted") || lower.contains("success") || lower.contains("started") {
            return Color(hex: 0x4ADE80)
        }
        return Color(white: 0.85)
    }
}
