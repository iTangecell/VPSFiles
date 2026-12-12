import AppIntents
import Foundation

// MARK: - Entidades (lo que Siri y Atajos pueden elegir)

struct ServerEntity: AppEntity {
    let id: UUID
    let name: String
    let address: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Servidor"
    static let defaultQuery = ServerQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(address)")
    }

    init(profile: ServerProfile) {
        id = profile.id
        name = profile.displayName
        address = profile.address
    }
}

struct ServerQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [ServerEntity] {
        ServerStore.loadSavedServers()
            .filter { identifiers.contains($0.id) }
            .map { ServerEntity(profile: $0) }
    }

    func suggestedEntities() async throws -> [ServerEntity] {
        ServerStore.loadSavedServers().map { ServerEntity(profile: $0) }
    }
}

struct SavedCommandEntity: AppEntity {
    /// "idServidor|idComando"
    let id: String
    let name: String
    let serverName: String
    let command: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Comando guardado"
    static let defaultQuery = SavedCommandQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(serverName) · \(command)")
    }

    static func all() -> [SavedCommandEntity] {
        ServerStore.loadSavedServers().flatMap { server in
            server.commands.map { saved in
                SavedCommandEntity(id: server.id.uuidString + "|" + saved.id.uuidString,
                                   name: saved.name,
                                   serverName: server.displayName,
                                   command: saved.command)
            }
        }
    }
}

struct SavedCommandQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SavedCommandEntity] {
        SavedCommandEntity.all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [SavedCommandEntity] {
        SavedCommandEntity.all()
    }
}

// MARK: - Conexión para Siri y Atajos

@MainActor
enum IntentRunner {
    static func server(_ id: UUID) throws -> ServerProfile {
        guard let server = ServerStore.loadSavedServers().first(where: { $0.id == id }) else {
            throw SessionError.message("No encontré ese servidor en VPS Files.")
        }
        return server
    }

    /// Conecta con la contraseña guardada, ejecuta el trabajo y desconecta.
    static func withSession<T>(_ server: ServerProfile, _ work: (SSHSession) async throws -> T) async throws -> T {
        guard let password = Keychain.load(account: server.id.uuidString), !password.isEmpty else {
            throw SessionError.message("Guarda la contraseña de «\(server.displayName)» en VPS Files para usarlo desde Siri o Atajos.")
        }
        let session = SSHSession()
        try await session.connect(to: server, password: password)
        do {
            let value = try await work(session)
            await session.disconnect()
            return value
        } catch {
            await session.disconnect()
            throw error
        }
    }

    static func shorten(_ text: String, limit: Int = 700) -> String {
        let clean = text.trimmed
        if clean.isEmpty { return "(sin salida)" }
        if clean.count <= limit { return clean }
        return String(clean.suffix(limit)) + "\n…"
    }
}

// MARK: - Acciones

struct RunSavedCommandIntent: AppIntent {
    static let title: LocalizedStringResource = "Ejecutar comando guardado"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Comando")
    var command: SavedCommandEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let parts = command.id.split(separator: "|").map(String.init)
        guard parts.count == 2,
              let serverID = UUID(uuidString: parts[0]),
              let commandID = UUID(uuidString: parts[1]) else {
            throw SessionError.message("Ese comando ya no existe.")
        }
        let server = try IntentRunner.server(serverID)
        guard let saved = server.commands.first(where: { $0.id == commandID }) else {
            throw SessionError.message("Ese comando ya no existe en «\(server.displayName)».")
        }

        let message: String = try await IntentRunner.withSession(server) { session in
            if saved.disconnects {
                try await session.runDisconnecting(saved.command, asRoot: saved.asRoot)
                return "Listo: se envió «\(saved.name)» a \(server.displayName)."
            }
            let result = try await session.run(saved.command, asRoot: saved.asRoot)
            let header = result.succeeded ? "✅ \(saved.name)" : "⚠️ \(saved.name) terminó con código \(result.exitCode ?? -1)"
            return header + "\n" + IntentRunner.shorten(result.output)
        }
        return .result(dialog: "\(message)")
    }
}

struct ServerStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Estado del VPS"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Servidor")
    var server: ServerEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let profile = try IntentRunner.server(server.id)
        let output: String = try await IntentRunner.withSession(profile) { session in
            try await session.run(SSHSession.statusScript).output
        }
        var values: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let pair = line.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { values[String(pair[0])] = String(pair[1]).trimmed }
        }
        var lines = ["🟢 \(profile.displayName) está en línea."]
        if let up = values["up"], !up.isEmpty { lines.append("Encendido: \(up)") }
        if let mem = values["mem"], !mem.isEmpty { lines.append("RAM: \(mem)") }
        if let disk = values["disk"], !disk.isEmpty { lines.append("Disco: \(disk)") }
        if let load = values["load"], !load.isEmpty { lines.append("Carga: \(load)") }
        let message = lines.joined(separator: "\n")
        return .result(dialog: "\(message)")
    }
}

struct RebootServerIntent: AppIntent {
    static let title: LocalizedStringResource = "Reiniciar VPS"
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Servidor")
    var server: ServerEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let profile = try IntentRunner.server(server.id)
        try await IntentRunner.withSession(profile) { session in
            try await session.runDisconnecting("reboot", asRoot: true)
        }
        let message = "Reiniciando \(profile.displayName). Estará disponible de nuevo en alrededor de un minuto."
        return .result(dialog: "\(message)")
    }
}

// MARK: - Frases de Siri

struct VPSShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RebootServerIntent(),
            phrases: [
                "Reinicia mi VPS con \(.applicationName)",
                "Reiniciar servidor en \(.applicationName)",
            ],
            shortTitle: "Reiniciar VPS",
            systemImageName: "arrow.clockwise.circle.fill"
        )
        AppShortcut(
            intent: ServerStatusIntent(),
            phrases: [
                "Estado de mi VPS en \(.applicationName)",
                "Cómo está mi servidor en \(.applicationName)",
            ],
            shortTitle: "Estado del VPS",
            systemImageName: "server.rack"
        )
        AppShortcut(
            intent: RunSavedCommandIntent(),
            phrases: [
                "Ejecuta un comando en \(.applicationName)",
                "Comando de VPS en \(.applicationName)",
            ],
            shortTitle: "Ejecutar comando",
            systemImageName: "bolt.fill"
        )
    }
}
