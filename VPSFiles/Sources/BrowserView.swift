import SwiftUI
import UIKit
import UniformTypeIdentifiers
import QuickLook

enum SortMode: String, CaseIterable, Identifiable {
    case name, size, type
    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: return "Nombre"
        case .size: return "Tamaño"
        case .type: return "Tipo"
        }
    }
    var icon: String {
        switch self {
        case .name: return "textformat"
        case .size: return "arrow.up.arrow.down"
        case .type: return "doc.on.doc"
        }
    }
}

struct FileBrowserView: View {
    @EnvironmentObject private var session: SSHSession
    let path: String

    @State private var items: [RemoteItem] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var infoText: String?
    @State private var search = ""
    @AppStorage("showHidden") private var showHidden = false
    @AppStorage("sortMode") private var sortModeRaw = SortMode.name.rawValue

    @State private var showImporter = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var renaming: RemoteItem?
    @State private var renameText = ""
    @State private var deleting: [RemoteItem] = []
    @State private var shareURL: URL?
    @State private var previewURL: URL?
    @State private var editorItem: RemoteItem?
    @State private var logItem: RemoteItem?
    @State private var permissionsItem: RemoteItem?
    @State private var compressing: [RemoteItem] = []
    @State private var isDropTargeted = false
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<String>()

    private var sortMode: SortMode { SortMode(rawValue: sortModeRaw) ?? .name }
    private var isRoot: Bool { path == session.startPath }
    private var isSelecting: Bool { editMode.isEditing }

    private var visibleItems: [RemoteItem] {
        var list = items
        if !showHidden { list = list.filter { !$0.isHidden } }
        if !search.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(search) } }
        return list.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            switch sortMode {
            case .name:
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .size:
                return (a.size ?? 0) > (b.size ?? 0)
            case .type:
                if a.fileExtension != b.fileExtension { return a.fileExtension < b.fileExtension }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    private var selectedItems: [RemoteItem] {
        items.filter { selection.contains($0.id) }
    }

    var body: some View {
        mainList
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .overlay { emptyOverlay }
            .overlay { dropOverlay }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .searchable(text: $search, prompt: "Buscar en esta carpeta")
            .navigationTitle(isSelecting ? selectionTitle : title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { browserToolbar }
            .task { await reload() }
            .refreshable { await reload() }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.folder, .item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                handleIncoming(urls)
            }
            .dropDestination(for: URL.self) { urls, _ in
                handleIncoming(urls)
                return !urls.isEmpty
            } isTargeted: { targeted in
                isDropTargeted = targeted
            }
            .quickLookPreview($previewURL)
            .modifier(BrowserSheets(
                path: path,
                shareURL: $shareURL,
                editorItem: $editorItem,
                logItem: $logItem,
                permissionsItem: $permissionsItem,
                compressing: $compressing,
                onChange: { Task { await reload() } },
                onCompressed: { name in
                    infoText = "Se creó «\(name)»."
                    Task { await reload() }
                }
            ))
            .alert("Nueva carpeta", isPresented: $showNewFolder) {
                TextField("Nombre", text: $newFolderName)
                Button("Crear") {
                    let name = newFolderName.trimmed
                    newFolderName = ""
                    guard !name.isEmpty else { return }
                    Task { await perform { try await session.createFolder(named: name, in: path) } }
                }
                Button("Cancelar", role: .cancel) { newFolderName = "" }
            }
            .alert("Renombrar",
                   isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                   presenting: renaming) { item in
                TextField("Nuevo nombre", text: $renameText)
                Button("Guardar") {
                    let newName = renameText.trimmed
                    guard !newName.isEmpty, newName != item.name else { return }
                    Task { await perform { try await session.rename(item, to: newName) } }
                }
                Button("Cancelar", role: .cancel) {}
            }
            .confirmationDialog(deleteTitle,
                                isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }),
                                titleVisibility: .visible) {
                Button("Eliminar", role: .destructive) {
                    let targets = deleting
                    endSelection()
                    Task {
                        await perform {
                            for item in targets {
                                try await session.delete(item)
                            }
                        }
                    }
                }
            } message: {
                Text(deleting.contains(where: { $0.isDirectory })
                     ? "Las carpetas se borran con todo su contenido. No se puede deshacer."
                     : "Esta acción no se puede deshacer.")
            }
            .alert("Listo",
                   isPresented: Binding(get: { infoText != nil }, set: { if !$0 { infoText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(infoText ?? "")
            }
    }

    // MARK: Lista

    /// La selección solo se activa en modo «Seleccionar». Si estuviera siempre activa,
    /// tocar una carpeta la marcaría en lugar de abrirla.
    private var selectionBinding: Binding<Set<String>>? {
        isSelecting ? $selection : nil
    }

    private var mainList: some View {
        List(selection: selectionBinding) {
            Section {
                PathHeader(path: path, count: visibleItems.count)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.orange)
                    .listRowBackground(Color.orange.opacity(0.12))
            }

            Section {
                ForEach(visibleItems) { item in
                    row(for: item)
                        .tag(item.id)
                        .listRowBackground(Color.white.opacity(0.05))
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            swipeButtons(for: item)
                        }
                        .contextMenu { menu(for: item) }
                }
            }
        }
        .environment(\.editMode, $editMode)
    }

    private var title: String {
        path == "/" ? "/" : (path as NSString).lastPathComponent
    }

    private var selectionTitle: String {
        selection.isEmpty ? "Selecciona elementos" : "\(selection.count) seleccionados"
    }

    private var deleteTitle: String {
        deleting.count == 1 ? "¿Eliminar «\(deleting[0].name)»?" : "¿Eliminar \(deleting.count) elementos?"
    }

    @ViewBuilder
    private func row(for item: RemoteItem) -> some View {
        if isSelecting {
            FileRow(item: item)
        } else if item.isDirectory {
            NavigationLink(value: item.path) {
                FileRow(item: item)
            }
        } else {
            Button {
                open(item)
            } label: {
                FileRow(item: item)
            }
            .foregroundStyle(Color.primary)
        }
    }

    @ViewBuilder
    private func swipeButtons(for item: RemoteItem) -> some View {
        Button { deleting = [item] } label: { Label("Borrar", systemImage: "trash") }
            .tint(Color.red)
        Button {
            renameText = item.name
            renaming = item
        } label: { Label("Renombrar", systemImage: "pencil") }
            .tint(Color.orange)
    }

    @ViewBuilder
    private func menu(for item: RemoteItem) -> some View {
        if item.isEditableText {
            Button { editorItem = item } label: { Label("Ver y editar", systemImage: "pencil.and.list.clipboard") }
        }
        if item.isPreviewable {
            Button { preview(item) } label: { Label("Vista previa", systemImage: "eye") }
        }
        if item.isLog {
            Button { logItem = item } label: { Label("Ver en vivo", systemImage: "waveform.path.ecg") }
        }
        if !item.isDirectory {
            Button { Task { await download(item) } } label: {
                Label("Descargar y compartir", systemImage: "square.and.arrow.down")
            }
        }
        Divider()
        Button { session.fileClipboard = FileClipboard(paths: [item.path], isMove: false) } label: {
            Label("Copiar", systemImage: "doc.on.doc")
        }
        Button { session.fileClipboard = FileClipboard(paths: [item.path], isMove: true) } label: {
            Label("Mover", systemImage: "arrow.right.doc.on.clipboard")
        }
        Button { compressing = [item] } label: { Label("Comprimir", systemImage: "archivebox") }
        if item.archiveSuffix != nil {
            Button { extract(item) } label: { Label("Descomprimir aquí", systemImage: "archivebox.circle") }
        }
        Divider()
        Button {
            renameText = item.name
            renaming = item
        } label: { Label("Renombrar", systemImage: "pencil") }
        Button { permissionsItem = item } label: { Label("Permisos", systemImage: "lock.shield") }
        Button { UIPasteboard.general.string = item.path } label: {
            Label("Copiar ruta", systemImage: "link")
        }
        Divider()
        Button(role: .destructive) { deleting = [item] } label: {
            Label("Eliminar", systemImage: "trash")
        }
    }

    // MARK: Barra de herramientas

    @ToolbarContentBuilder
    private var browserToolbar: some ToolbarContent {
        if isRoot && !isSelecting {
            ToolbarItem(placement: .topBarLeading) { ServerMenuButton() }
        }
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(selection.count == visibleItems.count && !visibleItems.isEmpty ? "Ninguno" : "Todos") {
                    toggleAll()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Listo") { endSelection() }
                    .fontWeight(.semibold)
            }
        }
        if !isSelecting {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showImporter = true } label: {
                    Image(systemName: "square.and.arrow.up.circle.fill").font(.title3)
                }
                Menu {
                    Button { startSelection() } label: { Label("Seleccionar", systemImage: "checkmark.circle") }
                    Button { showNewFolder = true } label: { Label("Nueva carpeta", systemImage: "folder.badge.plus") }
                    Button { showImporter = true } label: { Label("Subir archivos o carpetas", systemImage: "square.and.arrow.up") }
                    Divider()
                    Picker("Ordenar por", selection: $sortModeRaw) {
                        ForEach(SortMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.icon).tag(mode.rawValue)
                        }
                    }
                    Toggle(isOn: $showHidden) { Label("Mostrar ocultos", systemImage: "eye") }
                    Divider()
                    Button { UIPasteboard.general.string = path } label: {
                        Label("Copiar ruta", systemImage: "link")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle.fill").font(.title3)
                }
            }
        }
    }

    // MARK: Barra inferior

    @ViewBuilder
    private var bottomBar: some View {
        if isSelecting {
            selectionBar
        } else if let clipboard = session.fileClipboard {
            pasteBar(clipboard)
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 0) {
            barButton("Copiar", "doc.on.doc") {
                session.fileClipboard = FileClipboard(paths: selectedItems.map(\.path), isMove: false)
                endSelection()
            }
            barButton("Mover", "arrow.right.doc.on.clipboard") {
                session.fileClipboard = FileClipboard(paths: selectedItems.map(\.path), isMove: true)
                endSelection()
            }
            barButton("Comprimir", "archivebox") {
                compressing = selectedItems
            }
            barButton("Eliminar", "trash", tint: Color.red) {
                deleting = selectedItems
            }
        }
        .disabled(selection.isEmpty)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private func barButton(_ title: String, _ icon: String, tint: Color = Theme.accent,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption2)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
        }
    }

    private func pasteBar(_ clipboard: FileClipboard) -> some View {
        HStack(spacing: 10) {
            Image(systemName: clipboard.isMove ? "arrow.right.doc.on.clipboard" : "doc.on.clipboard")
                .font(.title3)
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(clipboard.paths.count) para \(clipboard.isMove ? "mover" : "copiar")")
                    .font(.subheadline.weight(.semibold))
                Text("Ve a la carpeta destino y toca Pegar")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancelar") { session.fileClipboard = nil }
                .font(.subheadline)
            Button("Pegar aquí") { paste(clipboard) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    // MARK: Superposiciones

    @ViewBuilder
    private var dropOverlay: some View {
        if isDropTargeted {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                .background(Theme.accent.opacity(0.08))
                .overlay(
                    Label("Suelta para subir aquí", systemImage: "square.and.arrow.down.on.square")
                        .font(.headline)
                        .foregroundStyle(Theme.accent)
                )
                .padding(10)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var emptyOverlay: some View {
        if isLoading && items.isEmpty {
            ProgressView()
        } else if !isLoading && errorText == nil && visibleItems.isEmpty {
            ContentUnavailableView(
                search.isEmpty ? "Carpeta vacía" : "Sin resultados",
                systemImage: search.isEmpty ? "folder" : "magnifyingglass",
                description: Text(search.isEmpty ? "Sube archivos o carpetas con el botón de arriba." : "Prueba con otro nombre.")
            )
        }
    }

    // MARK: Acciones

    /// Texto → editor; imágenes, PDF y videos → Vista previa; lo demás → descargar y compartir.
    private func open(_ item: RemoteItem) {
        if item.isEditableText {
            editorItem = item
        } else if item.isPreviewable {
            preview(item)
        } else {
            Task { await download(item) }
        }
    }

    private func preview(_ item: RemoteItem) {
        Task {
            do {
                previewURL = try await session.downloadForPreview(item)
            } catch {
                errorText = errorMessage(error)
            }
        }
    }

    private func extract(_ item: RemoteItem) {
        Task {
            do {
                let folder = try await session.extract(item, in: path)
                infoText = "Se descomprimió en la carpeta «\(folder)»."
                errorText = nil
            } catch {
                errorText = errorMessage(error)
            }
            await reload()
        }
    }

    private func paste(_ clipboard: FileClipboard) {
        Task { await perform { try await session.pasteClipboard(clipboard, into: path) } }
    }

    private func startSelection() {
        selection.removeAll()
        editMode = .active
    }

    private func endSelection() {
        selection.removeAll()
        editMode = .inactive
    }

    private func toggleAll() {
        if selection.count == visibleItems.count {
            selection.removeAll()
        } else {
            selection = Set(visibleItems.map(\.id))
        }
    }

    /// Sube archivos y carpetas elegidos o arrastrados.
    private func handleIncoming(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            await perform {
                for url in urls {
                    let accessing = url.startAccessingSecurityScopedResource()
                    let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                    if accessing { url.stopAccessingSecurityScopedResource() }
                    if isFolder {
                        try await session.uploadDirectory(localURL: url, toDirectory: path)
                    } else {
                        try await session.upload(localURL: url, toDirectory: path)
                    }
                }
            }
        }
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        do {
            items = try await session.list(path)
            errorText = nil
            let ids = Set(items.map(\.id))
            selection = selection.filter { ids.contains($0) }
        } catch {
            errorText = errorMessage(error)
        }
    }

    private func perform(_ action: @escaping () async throws -> Void) async {
        do {
            try await action()
            errorText = nil
        } catch {
            errorText = errorMessage(error)
        }
        await reload()
    }

    private func download(_ item: RemoteItem) async {
        do {
            shareURL = try await session.download(item)
        } catch {
            errorText = errorMessage(error)
        }
    }
}

/// Hojas del explorador, separadas para que el compilador revise la vista más rápido.
struct BrowserSheets: ViewModifier {
    @EnvironmentObject private var session: SSHSession

    let path: String
    @Binding var shareURL: URL?
    @Binding var editorItem: RemoteItem?
    @Binding var logItem: RemoteItem?
    @Binding var permissionsItem: RemoteItem?
    @Binding var compressing: [RemoteItem]
    let onChange: () -> Void
    let onCompressed: (String) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
                if let shareURL {
                    ShareSheet(url: shareURL)
                }
            }
            .sheet(item: $editorItem, onDismiss: onChange) { item in
                FileEditorView(item: item)
                    .environmentObject(session)
            }
            .sheet(item: $logItem) { item in
                NavigationStack {
                    LiveLogView(command: "tail -n 200 -F \(SSHSession.quote(item.path))",
                                asRoot: false, autoStart: true, showsCloseButton: true)
                }
                .environmentObject(session)
            }
            .sheet(item: $permissionsItem) { item in
                PermissionsSheet(item: item, onDone: onChange)
                    .environmentObject(session)
            }
            .sheet(isPresented: Binding(get: { !compressing.isEmpty }, set: { if !$0 { compressing = [] } })) {
                CompressSheet(items: compressing, directory: path) { name in
                    onCompressed(name)
                }
                .environmentObject(session)
            }
    }
}

// MARK: - Componentes

struct PathHeader: View {
    let path: String
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "externaldrive.fill")
                .foregroundStyle(Theme.accent)
            Text(path)
                .font(.caption.monospaced())
                .lineLimit(1)
                .truncationMode(.head)
            Spacer()
            Text("\(count)")
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Theme.accent.opacity(0.2)))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

struct FileRow: View {
    let item: RemoteItem

    var body: some View {
        HStack(spacing: 12) {
            FileIcon(item: item)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        if item.isDirectory { return item.isSymlink ? "Enlace a carpeta" : "Carpeta" }
        let kind = item.fileExtension.isEmpty ? "Archivo" : item.fileExtension.uppercased()
        guard let size = item.size else { return kind }
        return "\(kind) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))"
    }
}

struct FileIcon: View {
    let item: RemoteItem

    var body: some View {
        let style = FileIcon.style(for: item)
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(style.color.opacity(0.18))
                .frame(width: 40, height: 40)
                .overlay(
                    Image(systemName: style.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(style.color)
                )
            if item.isSymlink {
                Image(systemName: "arrow.turn.up.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(Circle().fill(Color.black.opacity(0.75)))
                    .offset(x: 3, y: 3)
            }
        }
    }

    static func style(for item: RemoteItem) -> (symbol: String, color: Color) {
        if item.isDirectory { return ("folder.fill", Theme.accent) }
        switch item.fileExtension {
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "svg", "bmp", "ico":
            return ("photo.fill", Color(hex: 0xEC4899))
        case "mp4", "mov", "mkv", "avi", "webm":
            return ("film.fill", Color(hex: 0xA78BFA))
        case "mp3", "wav", "m4a", "flac", "ogg", "aac":
            return ("music.note", Color(hex: 0xF97316))
        case "zip", "tar", "gz", "tgz", "rar", "7z", "bz2", "xz":
            return ("archivebox.fill", Color(hex: 0xFBBF24))
        case "pdf":
            return ("doc.richtext.fill", Color(hex: 0xF87171))
        case "txt", "md", "log", "csv":
            return ("doc.text.fill", Color(hex: 0xCBD5E1))
        case "sh", "py", "js", "ts", "json", "yml", "yaml", "conf", "php", "html", "css",
             "swift", "go", "rs", "env", "ini", "toml", "sql", "xml", "rb", "java", "c", "cpp", "h":
            return ("chevron.left.forwardslash.chevron.right", Color(hex: 0x4ADE80))
        case "db", "sqlite", "sqlite3":
            return ("cylinder.split.1x2.fill", Color(hex: 0x38BDF8))
        case "key", "pem", "crt", "pub":
            return ("key.fill", Color(hex: 0xFDE047))
        default:
            return ("doc.fill", Color(hex: 0x94A3B8))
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
