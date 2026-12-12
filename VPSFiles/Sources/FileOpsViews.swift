import SwiftUI

// MARK: - Permisos (chmod)

struct PermissionsSheet: View {
    @EnvironmentObject private var session: SSHSession
    @Environment(\.dismiss) private var dismiss

    let item: RemoteItem
    let onDone: () -> Void

    @State private var mode: UInt32
    @State private var recursive = false
    @State private var saving = false
    @State private var errorText: String?

    init(item: RemoteItem, onDone: @escaping () -> Void) {
        self.item = item
        self.onDone = onDone
        let defaultMode: UInt32 = item.isDirectory ? 0o755 : 0o644
        _mode = State(initialValue: (item.permissions ?? defaultMode) & 0o777)
    }

    private struct Who: Identifiable {
        let id: Int
        let title: String
        let shift: UInt32
    }

    private let groups = [
        Who(id: 0, title: "Dueño", shift: 6),
        Who(id: 1, title: "Grupo", shift: 3),
        Who(id: 2, title: "Otros", shift: 0),
    ]

    private var octalText: String {
        let text = String(mode & 0o777, radix: 8)
        return String(repeating: "0", count: max(0, 3 - text.count)) + text
    }

    private var symbolicText: String {
        let letters: [Character] = ["r", "w", "x"]
        var result = item.isDirectory ? "d" : "-"
        for index in 0..<9 {
            let bitValue: UInt32 = 1 << UInt32(8 - index)
            result.append(mode & bitValue != 0 ? letters[index % 3] : "-")
        }
        return result
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(octalText)
                            .font(.system(.largeTitle, design: .monospaced).weight(.bold))
                            .foregroundStyle(Theme.accent)
                        Spacer()
                        Text(symbolicText)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(item.path)
                }

                ForEach(groups) { who in
                    Section(who.title) {
                        Toggle("Leer", isOn: bit(4 << who.shift))
                        Toggle("Escribir", isOn: bit(2 << who.shift))
                        Toggle(item.isDirectory ? "Entrar a la carpeta" : "Ejecutar", isOn: bit(1 << who.shift))
                    }
                }

                Section("Atajos") {
                    presetButton(0o644, "Archivo normal")
                    presetButton(0o755, "Carpeta o script")
                    presetButton(0o600, "Privado (solo el dueño)")
                    presetButton(0o700, "Privado con ejecución")
                }

                if item.isDirectory {
                    Section {
                        Toggle("Aplicar también a todo su contenido", isOn: $recursive)
                    } footer: {
                        Text("Con esta opción, los archivos de dentro reciben exactamente los mismos permisos.")
                    }
                }

                if mode & 0o002 != 0 {
                    Section {
                        Label("Cualquier usuario del servidor podrá modificar esto.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.orange)
                            .font(.footnote)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("Permisos de \(item.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Aplicar") { Task { await apply() } }
                    }
                }
            }
            .alert("Error",
                   isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    private func bit(_ value: UInt32) -> Binding<Bool> {
        Binding(
            get: { mode & value != 0 },
            set: { isOn in
                if isOn { mode |= value } else { mode &= ~value }
            }
        )
    }

    private func presetButton(_ value: UInt32, _ title: String) -> some View {
        Button {
            mode = value
        } label: {
            HStack {
                Text(String(value, radix: 8))
                    .font(.system(.body, design: .monospaced).weight(.semibold))
                    .frame(width: 44, alignment: .leading)
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                if mode == value {
                    Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                }
            }
        }
    }

    private func apply() async {
        saving = true
        defer { saving = false }
        do {
            try await session.changePermissions(item, mode: mode, recursive: recursive)
            onDone()
            dismiss()
        } catch {
            errorText = errorMessage(error)
        }
    }
}

// MARK: - Comprimir

struct CompressSheet: View {
    @EnvironmentObject private var session: SSHSession
    @Environment(\.dismiss) private var dismiss

    let items: [RemoteItem]
    let directory: String
    let onDone: (String) -> Void

    @State private var name: String
    @State private var format: ArchiveFormat = .zip
    @State private var working = false
    @State private var errorText: String?

    init(items: [RemoteItem], directory: String, onDone: @escaping (String) -> Void) {
        self.items = items
        self.directory = directory
        self.onDone = onDone
        let suggested: String
        if items.count == 1, let first = items.first {
            suggested = first.name
        } else {
            let folder = (directory as NSString).lastPathComponent
            suggested = folder.isEmpty || folder == "/" ? "archivo" : folder
        }
        _name = State(initialValue: suggested)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Nombre del archivo") {
                    HStack(spacing: 4) {
                        TextField("Nombre", text: $name)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Text("." + format.fileExtension)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Picker("Formato", selection: $format) {
                        ForEach(ArchiveFormat.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Formato")
                } footer: {
                    Text(".zip se abre en cualquier computadora. .tar.gz es el más común en Linux y siempre está disponible en el servidor.")
                }
                Section("Se va a comprimir") {
                    ForEach(items) { item in
                        Label(item.name, systemImage: item.isDirectory ? "folder.fill" : "doc.fill")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("Comprimir")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Comprimir") { Task { await compress() } }
                            .disabled(items.isEmpty)
                    }
                }
            }
            .alert("Error",
                   isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    private func compress() async {
        working = true
        defer { working = false }
        do {
            let created = try await session.compress(items, in: directory, name: name, format: format)
            onDone(created)
            dismiss()
        } catch {
            errorText = errorMessage(error)
        }
    }
}
