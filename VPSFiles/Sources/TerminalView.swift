import SwiftUI
import UIKit

struct CommandTerminalView: View {
    @EnvironmentObject private var session: SSHSession
    @EnvironmentObject private var store: ServerStore

    @State private var input = ""
    @State private var entries: [CommandResult] = []
    @State private var cwd = ""
    @State private var running = false
    @State private var history: [String] = []
    @FocusState private var focused: Bool
    @State private var savingSnippet: Snippet?

    private let green = Color(hex: 0x4ADE80)
    private let quickCommands = ["ls -la", "pwd", "df -h", "free -h", "uptime", "whoami"]

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        welcome
                        ForEach(entries) { entry in
                            TerminalEntry(entry: entry, prompt: Self.shortPath(entry.directory ?? ""))
                                .id(entry.id)
                                .contextMenu {
                                    Button {
                                        savingSnippet = Snippet(nickname: "", command: entry.command)
                                    } label: {
                                        Label("Guardar en portapapeles", systemImage: "doc.on.clipboard")
                                    }
                                    Button { input = entry.command; focused = true } label: {
                                        Label("Volver a escribir", systemImage: "arrow.uturn.left")
                                    }
                                    Button { UIPasteboard.general.string = entry.output } label: {
                                        Label("Copiar salida", systemImage: "doc.on.doc")
                                    }
                                }
                        }
                        if running {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Ejecutando…")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: entries.count) {
                    if let last = entries.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
            .background(Color(hex: 0x05070F))

            quickBar
            inputBar
        }
        .navigationTitle("Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { ServerMenuButton() }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    if history.isEmpty {
                        Text("Sin historial")
                    }
                    ForEach(history.suffix(15).reversed(), id: \.self) { item in
                        Button(item) { input = item; focused = true }
                    }
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                }
                Button { entries.removeAll() } label: { Image(systemName: "trash") }
                    .disabled(entries.isEmpty)
            }
        }
        .onAppear {
            if cwd.isEmpty { cwd = session.startPath }
        }
        .sheet(item: $savingSnippet) { snippet in
            SnippetEditView(snippet: snippet, isNew: true) { saved in
                store.upsertSnippet(saved)
            }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Conectado a \(session.profile?.address ?? "")")
                .foregroundStyle(green)
            Text("Cada comando se ejecuta por separado; «cd» sí cambia de carpeta. Los programas interactivos (nano, vim, top) no funcionan aquí: usa, por ejemplo, «top -bn1».")
                .foregroundStyle(.secondary)
        }
        .font(.caption.monospaced())
    }

    private var savedCommands: [SavedCommand] {
        (store.server(id: session.profile?.id)?.commands ?? []).filter { !$0.disconnects }
    }

    private var quickBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.snippets) { snippet in
                    chip(snippet.nickname, icon: "doc.on.clipboard") { input = snippet.command; focused = true }
                }
                ForEach(savedCommands) { command in
                    chip(command.name, icon: command.icon) { input = command.command; focused = true }
                }
                ForEach(quickCommands, id: \.self) { command in
                    chip(command, icon: nil) { input = command; focused = true }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Color(hex: 0x0B1026))
    }

    private func chip(_ title: String, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.caption2) }
                Text(title).font(.caption.monospaced())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(Capsule().stroke(Theme.accent.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            Text("\(Self.shortPath(cwd)) $")
                .font(.footnote.monospaced().weight(.bold))
                .foregroundStyle(green)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: 110, alignment: .leading)
            TextField("escribe un comando", text: $input)
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .focused($focused)
                .onSubmit(send)
            if !input.trimmed.isEmpty {
                Button {
                    savingSnippet = Snippet(nickname: "", command: input.trimmed)
                } label: {
                    Image(systemName: "bookmark.circle").font(.title2)
                }
                .accessibilityLabel("Guardar en portapapeles")
            }
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill").font(.title2)
            }
            .disabled(input.trimmed.isEmpty || running)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func send() {
        let command = input.trimmed
        guard !command.isEmpty, !running else { return }
        input = ""
        if history.last != command { history.append(command) }
        if command == "clear" {
            entries.removeAll()
            return
        }
        Task { await execute(command) }
    }

    private func execute(_ command: String) async {
        running = true
        defer {
            running = false
            focused = true
        }
        let directory = cwd
        do {
            if command == "cd" || command.hasPrefix("cd ") {
                var target = String(command.dropFirst(2)).trimmed
                if target.isEmpty { target = "~" }
                let result = try await session.run("cd \(target) && pwd", in: directory)
                if result.exitCode == 0, let newPath = result.output.split(separator: "\n").last {
                    cwd = String(newPath)
                    entries.append(CommandResult(command: command, directory: directory, output: "", exitCode: 0))
                } else {
                    entries.append(CommandResult(command: command, directory: directory,
                                                 output: result.output, exitCode: result.exitCode))
                }
            } else {
                entries.append(try await session.run(command, in: directory))
            }
        } catch {
            entries.append(CommandResult(command: command, directory: directory,
                                         output: errorMessage(error), exitCode: -1))
        }
    }

    static func shortPath(_ path: String) -> String {
        if path.isEmpty { return "~" }
        if path == "/" { return "/" }
        return (path as NSString).lastPathComponent
    }
}

struct TerminalEntry: View {
    let entry: CommandResult
    let prompt: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            (Text("\(prompt) $ ").foregroundColor(Color(hex: 0x4ADE80))
             + Text(entry.command).foregroundColor(.white))
                .font(.footnote.monospaced().weight(.semibold))
            if !entry.output.isEmpty {
                Text(entry.output)
                    .font(.footnote.monospaced())
                    .foregroundStyle(Color(white: 0.85))
                    .textSelection(.enabled)
            }
            if let code = entry.exitCode, code != 0 {
                Text("código de salida \(code)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(Color(hex: 0xF87171))
            }
        }
    }
}
