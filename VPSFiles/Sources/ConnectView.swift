import SwiftUI

// MARK: - Lista de servidores

struct ServerListView: View {
    @EnvironmentObject private var store: ServerStore
    @EnvironmentObject private var session: SSHSession

    @State private var editing: ServerProfile?
    @State private var askPasswordFor: ServerProfile?
    @State private var typedPassword = ""
    @State private var connectingID: UUID?
    @State private var errorText: String?
    @State private var deleting: ServerProfile?
    @State private var showSnippets = false
    @State private var showSettings = false
    @EnvironmentObject private var lock: AppLock

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    header
                    if store.servers.isEmpty {
                        emptyState
                    } else {
                        ForEach(store.servers) { server in
                            Button {
                                start(server)
                            } label: {
                                ServerCard(server: server, isConnecting: connectingID == server.id)
                            }
                            .buttonStyle(.plain)
                            .disabled(connectingID != nil)
                            .contextMenu {
                                Button { editing = server } label: { Label("Editar", systemImage: "pencil") }
                                Button(role: .destructive) { deleting = server } label: {
                                    Label("Eliminar", systemImage: "trash")
                                }
                            }
                        }
                        Text("Mantén presionado un servidor para editarlo o eliminarlo.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 30)
            }
            .background(AppBackground())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSnippets = true } label: {
                        Label("Portapapeles", systemImage: "doc.on.clipboard.fill")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                    }
                    Button {
                        editing = ServerProfile(name: "", host: "", colorIndex: store.servers.count)
                    } label: {
                        Image(systemName: "plus.circle.fill").font(.title2)
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(lock)
            }
            .sheet(isPresented: $showSnippets) {
                NavigationStack {
                    SnippetsView(showsCloseButton: true)
                }
                .environmentObject(store)
                .environmentObject(session)
            }
            .sheet(item: $editing) { server in
                ServerEditView(server: server, isNew: store.server(id: server.id) == nil)
                    .environmentObject(store)
            }
            .alert("Contraseña",
                   isPresented: Binding(get: { askPasswordFor != nil }, set: { if !$0 { askPasswordFor = nil } }),
                   presenting: askPasswordFor) { server in
                SecureField("Contraseña", text: $typedPassword)
                Button("Conectar") {
                    let password = typedPassword
                    typedPassword = ""
                    Task { await connect(server, password: password) }
                }
                Button("Cancelar", role: .cancel) { typedPassword = "" }
            } message: { server in
                Text("Escribe la contraseña de \(server.address)")
            }
            .alert("No se pudo conectar",
                   isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorText ?? "")
            }
            .alert("Listo",
                   isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(session.notice ?? "")
            }
            .confirmationDialog("¿Eliminar este servidor?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible,
                                presenting: deleting) { server in
                Button("Eliminar \(server.displayName)", role: .destructive) { store.delete(server.id) }
            } message: { _ in
                Text("Se borran sus datos y comandos guardados en esta app. El VPS no se toca.")
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image("Logo")
                .resizable()
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .shadow(color: Theme.accent.opacity(0.45), radius: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text("VPS Files").font(.largeTitle.bold())
                Text("Tus servidores en el bolsillo")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "server.rack")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Theme.gradient(0))
            Text("Agrega tu primer servidor").font(.headline)
            Text("Guarda la IP, el usuario y la contraseña de tu VPS para conectarte con un toque.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                editing = ServerProfile(name: "", host: "")
            } label: {
                Label("Agregar servidor", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .glassCard()
        .padding(.top, 20)
    }

    private func start(_ server: ServerProfile) {
        if let saved = Keychain.load(account: server.id.uuidString), !saved.isEmpty {
            Task { await connect(server, password: saved) }
        } else {
            askPasswordFor = server
        }
    }

    private func connect(_ server: ServerProfile, password: String) async {
        connectingID = server.id
        defer { connectingID = nil }
        do {
            try await session.connect(to: server, password: password)
        } catch {
            errorText = errorMessage(error)
        }
    }
}

// MARK: - Tarjeta de servidor

struct ServerCard: View {
    let server: ServerProfile
    let isConnecting: Bool

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Theme.gradient(server.colorIndex))
                Image(systemName: "server.rack")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 54, height: 54)
            .shadow(color: Theme.palette(server.colorIndex)[0].opacity(0.5), radius: 10, y: 4)

            VStack(alignment: .leading, spacing: 4) {
                Text(server.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Text(server.address)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Label("\(server.commands.count) comandos", systemImage: "bolt.fill")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if isConnecting {
                ProgressView()
            } else {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
        }
        .glassCard()
        .contentShape(Rectangle())
    }
}

// MARK: - Crear / editar servidor

struct ServerEditView: View {
    @EnvironmentObject private var store: ServerStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: ServerProfile
    @State private var password: String
    @State private var savePassword = true
    @State private var portText: String
    private let isNew: Bool

    init(server: ServerProfile, isNew: Bool) {
        _draft = State(initialValue: server)
        _password = State(initialValue: Keychain.load(account: server.id.uuidString) ?? "")
        _portText = State(initialValue: String(server.port))
        self.isNew = isNew
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Identificación") {
                    TextField("Nombre (ej. VPS Producción)", text: $draft.name)
                    HStack(spacing: 12) {
                        ForEach(0..<Theme.palettes.count, id: \.self) { index in
                            Circle()
                                .fill(Theme.gradient(index))
                                .frame(width: 30, height: 30)
                                .overlay(Circle().stroke(Color.white, lineWidth: draft.colorIndex == index ? 3 : 0))
                                .onTapGesture { draft.colorIndex = index }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Conexión") {
                    TextField("IP o dominio", text: $draft.host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Puerto", text: $portText)
                        .keyboardType(.numberPad)
                    TextField("Usuario", text: $draft.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Contraseña", text: $password)
                    Toggle("Guardar contraseña", isOn: $savePassword)
                }

                Section {
                    TextField("Automática (tu carpeta personal)", text: $draft.startPath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Carpeta inicial")
                } footer: {
                    Text("La contraseña se guarda cifrada en el Llavero de este iPhone.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle(isNew ? "Nuevo servidor" : "Editar servidor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") { save() }
                        .disabled(draft.host.trimmed.isEmpty || draft.username.trimmed.isEmpty)
                }
            }
        }
    }

    private func save() {
        var server = draft
        server.host = server.host.trimmed
        server.username = server.username.trimmed
        server.startPath = server.startPath.trimmed
        server.port = Int(portText.trimmed) ?? 22
        store.upsert(server)
        if savePassword && !password.isEmpty {
            Keychain.save(password, account: server.id.uuidString)
        } else {
            Keychain.delete(account: server.id.uuidString)
        }
        dismiss()
    }
}
