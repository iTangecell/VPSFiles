import SwiftUI

/// Ver y editar un archivo de texto del servidor.
struct FileEditorView: View {
    @EnvironmentObject private var session: SSHSession
    @Environment(\.dismiss) private var dismiss

    let item: RemoteItem

    @State private var text = ""
    @State private var original = ""
    @State private var loading = true
    @State private var saving = false
    @State private var errorText: String?
    @State private var confirmDiscard = false

    private var hasChanges: Bool { text != original }

    var body: some View {
        NavigationStack {
            content
                .background(Color(hex: 0x05070F))
                .navigationTitle(item.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbarContent }
                .task { await load() }
                .alert("Error",
                       isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(errorText ?? "")
                }
                .confirmationDialog("¿Descartar los cambios?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                    Button("Descartar", role: .destructive) { dismiss() }
                }
        }
        .interactiveDismissDisabled(hasChanges)
    }

    @ViewBuilder
    private var content: some View {
        if loading {
            ProgressView("Abriendo…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                TextEditor(text: $text)
                    .font(.system(.footnote, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 8)
                infoBar
            }
        }
    }

    private var infoBar: some View {
        HStack {
            Text(item.path)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer()
            Text("\(text.split(separator: "\n", omittingEmptySubsequences: false).count) líneas")
            if hasChanges {
                Text("· sin guardar").foregroundStyle(Color.orange)
            }
        }
        .font(.caption2.monospaced())
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(hex: 0x0B1026))
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(hasChanges ? "Cancelar" : "Cerrar") {
                if hasChanges { confirmDiscard = true } else { dismiss() }
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            if saving {
                ProgressView()
            } else {
                Button("Guardar") { Task { await save() } }
                    .disabled(!hasChanges || loading)
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let content = try await session.readText(item)
            text = content
            original = content
        } catch {
            errorText = errorMessage(error)
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await session.writeText(text, to: item.path)
            original = text
            dismiss()
        } catch {
            errorText = errorMessage(error)
        }
    }
}
