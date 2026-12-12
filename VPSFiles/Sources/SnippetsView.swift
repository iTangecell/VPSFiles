import SwiftUI
import UIKit

/// Portapapeles de comandos con apodo.
struct SnippetsView: View {
    @EnvironmentObject private var store: ServerStore
    @EnvironmentObject private var session: SSHSession
    @Environment(\.dismiss) private var dismiss

    /// true cuando se abre como hoja desde la lista de servidores.
    var showsCloseButton = false

    @State private var search = ""
    @State private var editing: Snippet?
    @State private var deleting: Snippet?
    @State private var toast: String?
    @State private var runningID: UUID?
    @State private var result: CommandResult?
    @State private var errorText: String?

    private var filtered: [Snippet] {
        guard !search.isEmpty else { return store.snippets }
        return store.snippets.filter {
            $0.nickname.localizedCaseInsensitiveContains(search)
                || $0.command.localizedCaseInsensitiveContains(search)
                || $0.note.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(filtered) { snippet in
                    row(for: snippet)
                }
            } footer: {
                if !store.snippets.isEmpty {
                    Text(footerText)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .overlay { emptyOverlay }
        .overlay(alignment: .bottom) {
            if let toast {
                Label(toast, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: toast)
        .searchable(text: $search, prompt: "Buscar por apodo o comando")
        .navigationTitle("Portapapeles")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCloseButton {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
            if !showsCloseButton && session.isConnected {
                ToolbarItem(placement: .topBarLeading) { ServerMenuButton() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editing = Snippet(nickname: "", command: "")
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title3)
                }
            }
        }
        .sheet(item: $editing) { snippet in
            SnippetEditView(snippet: snippet, isNew: !store.snippets.contains { $0.id == snippet.id }) { saved in
                store.upsertSnippet(saved)
            }
        }
        .sheet(item: $result) { result in
            OutputSheet(result: result)
        }
        .confirmationDialog("¿Eliminar este comando guardado?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible,
                            presenting: deleting) { snippet in
            Button("Eliminar «\(snippet.nickname)»", role: .destructive) { store.deleteSnippet(snippet.id) }
        }
        .alert("Error",
               isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private var footerText: String {
        let base = "Toca para copiar. Desliza a la izquierda para editar o borrar"
        return session.isConnected ? base + " y a la derecha para ejecutar." : base + "."
    }

    private var serverName: String {
        session.profile?.displayName ?? "el servidor"
    }

    private func row(for snippet: Snippet) -> some View {
        let running: Bool = runningID == snippet.id
        return Button {
            copy(snippet)
        } label: {
            SnippetRow(snippet: snippet, isRunning: running)
        }
        .foregroundStyle(Color.primary)
        .listRowBackground(Color.white.opacity(0.05))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            trailingActions(for: snippet)
        }
        .swipeActions(edge: .leading) {
            leadingActions(for: snippet)
        }
        .contextMenu {
            menuActions(for: snippet)
        }
    }

    @ViewBuilder
    private func trailingActions(for snippet: Snippet) -> some View {
        Button { deleting = snippet } label: { Label("Borrar", systemImage: "trash") }
            .tint(Color.red)
        Button { editing = snippet } label: { Label("Editar", systemImage: "pencil") }
            .tint(Color.orange)
    }

    @ViewBuilder
    private func leadingActions(for snippet: Snippet) -> some View {
        if session.isConnected {
            Button { Task { await run(snippet) } } label: { Label("Ejecutar", systemImage: "play.fill") }
                .tint(Color.green)
        }
    }

    @ViewBuilder
    private func menuActions(for snippet: Snippet) -> some View {
        Button { copy(snippet) } label: { Label("Copiar", systemImage: "doc.on.doc") }
        if session.isConnected {
            Button { Task { await run(snippet) } } label: {
                Label("Ejecutar en " + serverName, systemImage: "play.fill")
            }
        }
        Button { editing = snippet } label: { Label("Editar", systemImage: "pencil") }
        Divider()
        Button(role: .destructive) { deleting = snippet } label: { Label("Eliminar", systemImage: "trash") }
    }

    @ViewBuilder
    private var emptyOverlay: some View {
        if store.snippets.isEmpty {
            ContentUnavailableView {
                Label("Sin comandos guardados", systemImage: "doc.on.clipboard")
            } description: {
                Text("Guarda comandos que usas seguido con un apodo fácil de recordar, por ejemplo «ver logs de nginx».")
            } actions: {
                Button("Guardar un comando") { editing = Snippet(nickname: "", command: "") }
                    .buttonStyle(.borderedProminent)
            }
        } else if filtered.isEmpty {
            ContentUnavailableView.search(text: search)
        }
    }

    private func copy(_ snippet: Snippet) {
        UIPasteboard.general.string = snippet.command
        showToast("«\(snippet.nickname)» copiado")
    }

    private func run(_ snippet: Snippet) async {
        runningID = snippet.id
        defer { runningID = nil }
        do {
            result = try await session.run(snippet.command)
        } catch {
            errorText = errorMessage(error)
        }
    }

    private func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if toast == text { toast = nil }
        }
    }
}

struct SnippetRow: View {
    let snippet: Snippet
    let isRunning: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.gradient(colorIndex).opacity(0.85))
                if isRunning {
                    ProgressView().tint(.white)
                } else {
                    Text(initial)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 4) {
                Text(snippet.nickname)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Text(snippet.command)
                    .font(.caption.monospaced())
                    .foregroundStyle(Color(hex: 0x4ADE80))
                    .lineLimit(2)
                if !snippet.note.isEmpty {
                    Text(snippet.note)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "doc.on.doc")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }

    /// Color estable según el apodo (no cambia entre aperturas de la app).
    private var colorIndex: Int {
        snippet.nickname.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 997 }
    }

    private var initial: String {
        String(snippet.nickname.trimmed.first ?? "#").uppercased()
    }
}

struct SnippetEditView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Snippet
    let isNew: Bool
    let onSave: (Snippet) -> Void

    init(snippet: Snippet, isNew: Bool, onSave: @escaping (Snippet) -> Void) {
        _draft = State(initialValue: snippet)
        self.isNew = isNew
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Apodo") {
                    TextField("Ej. Logs de nginx", text: $draft.nickname)
                }
                Section {
                    TextField("Ej. tail -n 100 /var/log/nginx/error.log", text: $draft.command, axis: .vertical)
                        .font(.body.monospaced())
                        .lineLimit(2...8)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if UIPasteboard.general.hasStrings {
                        Button {
                            if let text = UIPasteboard.general.string { draft.command = text }
                        } label: {
                            Label("Pegar del portapapeles del iPhone", systemImage: "doc.on.clipboard")
                        }
                    }
                } header: {
                    Text("Comando")
                }
                Section("Nota (opcional)") {
                    TextField("Para qué sirve, en qué servidor se usa…", text: $draft.note, axis: .vertical)
                        .lineLimit(1...4)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle(isNew ? "Guardar comando" : "Editar comando")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        var snippet = draft
                        snippet.command = snippet.command.trimmed
                        snippet.nickname = snippet.nickname.trimmed
                        snippet.note = snippet.note.trimmed
                        if snippet.nickname.isEmpty { snippet.nickname = String(snippet.command.prefix(24)) }
                        onSave(snippet)
                        dismiss()
                    }
                    .disabled(draft.command.trimmed.isEmpty)
                }
            }
        }
    }
}
