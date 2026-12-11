import SwiftUI
import UIKit

struct BrowserView: View {
    @EnvironmentObject private var service: SFTPService
    let path: String

    @State private var items: [RemoteItem] = []
    @State private var isLoading = false
    @State private var busyMessage: String?
    @State private var errorText: String?

    @State private var showImporter = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var renaming: RemoteItem?
    @State private var renameText = ""
    @State private var shareURL: URL?

    var body: some View {
        List {
            if let errorText {
                Text(errorText).foregroundStyle(.red).font(.footnote)
            }
            ForEach(items) { item in
                row(for: item)
                    .swipeActions {
                        Button(role: .destructive) {
                            run("Borrando…") { try await service.delete(item) }
                        } label: { Label("Borrar", systemImage: "trash") }
                        Button {
                            renameText = item.name
                            renaming = item
                        } label: { Label("Renombrar", systemImage: "pencil") }
                        .tint(.orange)
                    }
            }
        }
        .overlay {
            if isLoading && items.isEmpty { ProgressView() }
            if let busyMessage {
                VStack(spacing: 8) {
                    ProgressView()
                    Text(busyMessage).font(.footnote)
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .navigationTitle(path == "/" ? "/" : (path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("Salir") { Task { await service.disconnect() } }
            }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { showNewFolder = true } label: { Image(systemName: "folder.badge.plus") }
                Button { showImporter = true } label: { Image(systemName: "square.and.arrow.up") }
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.item],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            run("Subiendo \(urls.count) archivo(s)…") {
                for url in urls {
                    try await service.upload(localURL: url, toDirectory: path)
                }
            }
        }
        .alert("Nueva carpeta", isPresented: $showNewFolder) {
            TextField("Nombre", text: $newFolderName)
            Button("Crear") {
                let name = newFolderName
                newFolderName = ""
                guard !name.isEmpty else { return }
                run("Creando…") { try await service.createFolder(named: name, in: path) }
            }
            Button("Cancelar", role: .cancel) { newFolderName = "" }
        }
        .alert("Renombrar", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("Nuevo nombre", text: $renameText)
            Button("Guardar") {
                guard let item = renaming, !renameText.isEmpty else { return }
                let newName = renameText
                run("Renombrando…") { try await service.rename(item, to: newName) }
            }
            Button("Cancelar", role: .cancel) {}
        }
        .sheet(isPresented: Binding(
            get: { shareURL != nil },
            set: { if !$0 { shareURL = nil } }
        )) {
            if let shareURL { ShareSheet(url: shareURL) }
        }
    }

    @ViewBuilder
    private func row(for item: RemoteItem) -> some View {
        if item.isDirectory {
            NavigationLink(value: item.path) {
                Label(item.name, systemImage: "folder.fill")
            }
        } else {
            Button {
                run("Descargando \(item.name)…") {
                    let url = try await service.download(item)
                    shareURL = url
                }
            } label: {
                HStack {
                    Label(item.name, systemImage: "doc")
                    Spacer()
                    if let size = item.size {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .foregroundStyle(.primary)
        }
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        do {
            items = try await service.list(path)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func run(_ message: String, _ action: @escaping () async throws -> Void) {
        Task {
            busyMessage = message
            defer { busyMessage = nil }
            do {
                try await action()
                errorText = nil
            } catch {
                errorText = error.localizedDescription
            }
            await reload()
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
