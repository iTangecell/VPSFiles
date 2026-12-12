import SwiftUI

struct CommandsView: View {
    @EnvironmentObject private var session: SSHSession
    @EnvironmentObject private var store: ServerStore

    @State private var stats: [String: String] = [:]
    @State private var loadingStats = false
    @State private var runningID: UUID?
    @State private var confirming: SavedCommand?
    @State private var editing: SavedCommand?
    @State private var result: CommandResult?
    @State private var errorText: String?

    private var serverID: UUID? { session.profile?.id }
    private var commands: [SavedCommand] { store.server(id: serverID)?.commands ?? [] }
    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StatusCard(server: store.server(id: serverID) ?? session.profile,
                           stats: stats,
                           loading: loadingStats)

                toolsGrid

                HStack {
                    Text("Comandos rápidos").font(.title3.bold())
                    Spacer()
                    Button {
                        editing = SavedCommand(name: "", command: "")
                    } label: {
                        Label("Nuevo", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
                }

                if commands.isEmpty {
                    Text("No hay comandos. Toca «Nuevo» para agregar uno o elegir una plantilla.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .glassCard()
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(commands) { command in
                            Button {
                                tap(command)
                            } label: {
                                CommandTile(command: command, isRunning: runningID == command.id)
                            }
                            .buttonStyle(.plain)
                            .disabled(runningID != nil)
                            .contextMenu {
                                Button { editing = command } label: { Label("Editar", systemImage: "pencil") }
                                Button(role: .destructive) {
                                    if let serverID { store.deleteCommand(command.id, serverID: serverID) }
                                } label: { Label("Eliminar", systemImage: "trash") }
                            }
                        }
                    }
                    Text("Mantén presionado un comando para editarlo o borrarlo. Cada servidor tiene sus propios comandos.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .background(AppBackground())
        .navigationTitle("Comandos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { ServerMenuButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await loadStats() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(loadingStats)
            }
        }
        .task { await loadStats() }
        .refreshable { await loadStats() }
        .confirmationDialog("¿Ejecutar este comando?",
                            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible,
                            presenting: confirming) { command in
            Button(command.disconnects ? "Sí, \(command.name.lowercased())" : "Ejecutar",
                   role: command.disconnects ? ButtonRole.destructive : nil) {
                Task { await execute(command) }
            }
        } message: { command in
            Text(command.disconnects
                 ? "Se ejecutará «\(command.command)» y la app se desconectará."
                 : "Se ejecutará «\(command.command)» en el servidor.")
        }
        .sheet(item: $editing) { command in
            CommandEditView(command: command, isNew: !commands.contains { $0.id == command.id }) { saved in
                if let serverID { store.upsertCommand(saved, serverID: serverID) }
            }
        }
        .sheet(item: $result) { result in
            OutputSheet(result: result)
        }
        .alert("Error",
               isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private var toolsGrid: some View {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)], spacing: 10) {
                NavigationLink {
                    LiveLogView()
                } label: {
                    ToolCard(title: "Logs en vivo", icon: "waveform.path.ecg",
                             colors: [Color(hex: 0x4ADE80), Color(hex: 0x0EA5E9)])
                }
                NavigationLink {
                    ServicesView()
                } label: {
                    ToolCard(title: "Servicios", icon: "gearshape.2.fill",
                             colors: [Color(hex: 0xA78BFA), Color(hex: 0x6366F1)])
                }
                NavigationLink {
                    DockerView()
                } label: {
                    ToolCard(title: "Docker", icon: "shippingbox.fill",
                             colors: [Color(hex: 0x38BDF8), Color(hex: 0x2563EB)])
                }
            }
            .buttonStyle(.plain)
    }

    private func tap(_ command: SavedCommand) {
        if command.confirm || command.disconnects {
            confirming = command
        } else {
            Task { await execute(command) }
        }
    }

    private func execute(_ command: SavedCommand) async {
        runningID = command.id
        defer { runningID = nil }
        do {
            if command.disconnects {
                try await session.runDisconnecting(command.command, asRoot: command.asRoot)
            } else {
                result = try await session.run(command.command, asRoot: command.asRoot)
            }
        } catch {
            errorText = errorMessage(error)
        }
    }

    private func loadStats() async {
        loadingStats = true
        defer { loadingStats = false }
        guard let output = try? await session.run(SSHSession.statusScript).output else { return }
        var values: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                values[String(parts[0])] = String(parts[1]).trimmed
            }
        }
        stats = values
    }
}

// MARK: - Herramientas

struct ToolCard: View {
    let title: String
    let icon: String
    let colors: [Color]

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 44, height: 44)
            .shadow(color: colors[0].opacity(0.45), radius: 8, y: 3)
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

// MARK: - Estado del servidor

struct StatusCard: View {
    let server: ServerProfile?
    let stats: [String: String]
    let loading: Bool

    private var subtitle: String {
        if let os = stats["os"], !os.isEmpty { return os }
        return server?.address ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.gradient(server?.colorIndex ?? 0))
                    Image(systemName: "server.rack")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 46, height: 46)

                VStack(alignment: .leading, spacing: 2) {
                    Text(server?.displayName ?? "Servidor").font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if loading {
                    ProgressView()
                } else {
                    HStack(spacing: 5) {
                        Circle().fill(Color.green).frame(width: 8, height: 8)
                        Text("En línea").font(.caption.weight(.semibold)).foregroundStyle(Color.green)
                    }
                }
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                StatTile(title: "Encendido", value: stats["up"], icon: "clock.fill", color: Color(hex: 0x4ADE80))
                StatTile(title: "Carga", value: stats["load"], icon: "speedometer", color: Color(hex: 0xFBBF24))
                StatTile(title: "RAM", value: stats["mem"], icon: "memorychip.fill", color: Color(hex: 0xA78BFA))
                StatTile(title: "Disco /", value: stats["disk"], icon: "internaldrive.fill", color: Theme.accent)
            }
        }
        .glassCard()
    }
}

struct StatTile: View {
    let title: String
    let value: String?
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(color)
            Text(displayValue)
                .font(.footnote.weight(.medium).monospacedDigit())
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.opacity(0.1)))
    }

    private var displayValue: String {
        guard let value, !value.isEmpty else { return "—" }
        return value
    }
}

// MARK: - Botón de comando

struct CommandTile: View {
    let command: SavedCommand
    let isRunning: Bool

    private var tint: [Color] {
        command.disconnects
            ? [Color(hex: 0xF97316), Color(hex: 0xEC4899)]
            : [Theme.accent, Color(hex: 0x6366F1)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ZStack {
                    Circle().fill(LinearGradient(colors: tint, startPoint: .topLeading, endPoint: .bottomTrailing))
                    if isRunning {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: command.icon)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 40, height: 40)
                .shadow(color: tint[0].opacity(0.45), radius: 8, y: 3)
                Spacer()
                if command.asRoot {
                    Image(systemName: "lock.shield.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(command.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(command.command)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(LinearGradient(colors: tint.map { $0.opacity(0.5) }, startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1)
        )
    }
}

// MARK: - Crear / editar comando

struct CommandEditView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SavedCommand
    let isNew: Bool
    let onSave: (SavedCommand) -> Void

    init(command: SavedCommand, isNew: Bool, onSave: @escaping (SavedCommand) -> Void) {
        _draft = State(initialValue: command)
        self.isNew = isNew
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Comando") {
                    TextField("Nombre (ej. Reiniciar Nginx)", text: $draft.name)
                    TextField("Ej. systemctl restart nginx", text: $draft.command, axis: .vertical)
                        .font(.body.monospaced())
                        .lineLimit(2...6)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("Icono") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(SavedCommand.iconChoices, id: \.self) { icon in
                            Image(systemName: icon)
                                .font(.title3)
                                .foregroundStyle(draft.icon == icon ? Theme.accent : Color.primary)
                                .frame(width: 42, height: 42)
                                .background(Circle().fill(draft.icon == icon ? Theme.accent.opacity(0.25) : Color.white.opacity(0.05)))
                                .onTapGesture { draft.icon = icon }
                        }
                    }
                    .padding(.vertical, 6)
                }

                Section {
                    Toggle("Ejecutar como administrador", isOn: $draft.asRoot)
                    Toggle("Pedir confirmación", isOn: $draft.confirm)
                    Toggle("Cierra la conexión (reinicio / apagado)", isOn: $draft.disconnects)
                } header: {
                    Text("Opciones")
                } footer: {
                    Text("Como administrador: si no entras como root, se usa sudo sin contraseña. Los comandos que cierran la conexión se ejecutan en segundo plano y la app se desconecta sola.")
                }

                Section("Plantillas") {
                    ForEach(SavedCommand.templates, id: \.name) { template in
                        Button {
                            draft.name = template.name
                            draft.command = template.command
                            draft.icon = template.icon
                            draft.asRoot = template.asRoot
                            draft.confirm = template.confirm
                            draft.disconnects = template.disconnects
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: template.icon)
                                    .foregroundStyle(template.disconnects ? Color(hex: 0xF97316) : Theme.accent)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(template.name).foregroundStyle(.primary)
                                    Text(template.command)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle(isNew ? "Nuevo comando" : "Editar comando")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        var command = draft
                        command.command = command.command.trimmed
                        command.name = command.name.trimmed
                        if command.name.isEmpty { command.name = String(command.command.prefix(24)) }
                        onSave(command)
                        dismiss()
                    }
                    .disabled(draft.command.trimmed.isEmpty)
                }
            }
        }
    }
}

// MARK: - Resultado

struct OutputSheet: View {
    let result: CommandResult
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: result.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(result.succeeded ? Color.green : Color.red)
                        Text(result.succeeded
                             ? "Completado"
                             : "Terminó con código \(result.exitCode.map { String($0) } ?? "?")")
                            .font(.subheadline.weight(.semibold))
                    }
                    Text("$ \(result.command)")
                        .font(.footnote.monospaced())
                        .foregroundStyle(Color(hex: 0x4ADE80))
                    Text(result.output.isEmpty ? "(sin salida)" : result.output)
                        .font(.footnote.monospaced())
                        .foregroundStyle(Color(white: 0.88))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .background(Color(hex: 0x05070F))
            .navigationTitle("Resultado")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: result.output)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
