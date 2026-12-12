import Foundation

struct SavedCommand: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var command: String
    var icon: String = "bolt.fill"
    /// Si no entras como root, se ejecuta con sudo (sin contraseña).
    var asRoot: Bool = false
    var confirm: Bool = false
    /// Reinicio/apagado: se lanza en segundo plano y la app se desconecta.
    var disconnects: Bool = false

    static var defaults: [SavedCommand] {
        [
            SavedCommand(name: "Reiniciar VPS", command: "reboot", icon: "arrow.clockwise.circle.fill",
                         asRoot: true, confirm: true, disconnects: true),
            SavedCommand(name: "Uso de disco", command: "df -h", icon: "internaldrive.fill"),
            SavedCommand(name: "Memoria", command: "free -h", icon: "memorychip.fill"),
            SavedCommand(name: "Procesos", command: "ps aux --sort=-%cpu | head -n 15", icon: "cpu.fill"),
        ]
    }

    static var templates: [SavedCommand] {
        [
            SavedCommand(name: "Reiniciar VPS", command: "reboot", icon: "arrow.clockwise.circle.fill",
                         asRoot: true, confirm: true, disconnects: true),
            SavedCommand(name: "Apagar VPS", command: "shutdown -h now", icon: "power",
                         asRoot: true, confirm: true, disconnects: true),
            SavedCommand(name: "Reiniciar Nginx", command: "systemctl restart nginx", icon: "globe",
                         asRoot: true, confirm: true),
            SavedCommand(name: "Reiniciar Apache", command: "systemctl restart apache2", icon: "globe",
                         asRoot: true, confirm: true),
            SavedCommand(name: "Reiniciar Docker", command: "systemctl restart docker", icon: "shippingbox.fill",
                         asRoot: true, confirm: true),
            SavedCommand(name: "Contenedores", command: "docker ps --format 'table {{.Names}}\\t{{.Status}}'",
                         icon: "shippingbox.fill", asRoot: true),
            SavedCommand(name: "Reiniciar contenedores", command: "docker restart $(docker ps -q)",
                         icon: "arrow.triangle.2.circlepath", asRoot: true, confirm: true),
            SavedCommand(name: "PM2 reiniciar todo", command: "pm2 restart all", icon: "flame.fill", confirm: true),
            SavedCommand(name: "Actualizar paquetes", command: "apt-get update && apt-get -y upgrade",
                         icon: "arrow.down.circle.fill", asRoot: true, confirm: true),
            SavedCommand(name: "Servicios con fallas", command: "systemctl --failed --no-pager",
                         icon: "exclamationmark.triangle.fill"),
            SavedCommand(name: "Logs del sistema", command: "journalctl -n 60 --no-pager",
                         icon: "doc.text.fill", asRoot: true),
            SavedCommand(name: "Puertos abiertos", command: "ss -tulpn", icon: "network", asRoot: true),
            SavedCommand(name: "Uso de disco", command: "df -h", icon: "internaldrive.fill"),
            SavedCommand(name: "Memoria", command: "free -h", icon: "memorychip.fill"),
        ]
    }

    static let iconChoices = [
        "bolt.fill", "arrow.clockwise.circle.fill", "power", "terminal.fill", "server.rack", "globe",
        "shippingbox.fill", "flame.fill", "internaldrive.fill", "memorychip.fill", "cpu.fill", "network",
        "doc.text.fill", "arrow.down.circle.fill", "lock.fill", "wrench.and.screwdriver.fill",
        "arrow.triangle.2.circlepath", "exclamationmark.triangle.fill",
    ]
}

/// Comando guardado en el portapapeles, con apodo. Es común a todos los servidores.
struct Snippet: Identifiable, Codable, Hashable {
    var id = UUID()
    var nickname: String
    var command: String
    var note: String = ""
}

struct ServerProfile: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var host: String
    var port: Int = 22
    var username: String = "root"
    var startPath: String = ""
    var colorIndex: Int = 0
    var commands: [SavedCommand] = SavedCommand.defaults

    var displayName: String { name.trimmed.isEmpty ? host : name }
    var address: String { "\(username)@\(host)" + (port == 22 ? "" : ":\(port)") }
}

@MainActor
final class ServerStore: ObservableObject {
    @Published var servers: [ServerProfile] = [] {
        didSet { save() }
    }

    @Published var snippets: [Snippet] = [] {
        didSet { saveSnippets() }
    }

    private let key = "servers.v1"
    private let snippetsKey = "snippets.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: snippetsKey),
           let decoded = try? JSONDecoder().decode([Snippet].self, from: data) {
            snippets = decoded
        }
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([ServerProfile].self, from: data) {
            servers = decoded
        } else {
            migrateLegacy()
        }
    }

    /// Lectura directa de los servidores guardados (para Siri y Atajos, fuera de la interfaz).
    nonisolated static func loadSavedServers() -> [ServerProfile] {
        guard let data = UserDefaults.standard.data(forKey: "servers.v1"),
              let servers = try? JSONDecoder().decode([ServerProfile].self, from: data) else { return [] }
        return servers
    }

    func server(id: UUID?) -> ServerProfile? {
        guard let id else { return nil }
        return servers.first { $0.id == id }
    }

    func upsert(_ server: ServerProfile) {
        if let index = servers.firstIndex(where: { $0.id == server.id }) {
            servers[index] = server
        } else {
            servers.append(server)
        }
    }

    func delete(_ id: UUID) {
        servers.removeAll { $0.id == id }
        Keychain.delete(account: id.uuidString)
    }

    func upsertCommand(_ command: SavedCommand, serverID: UUID) {
        guard let i = servers.firstIndex(where: { $0.id == serverID }) else { return }
        if let j = servers[i].commands.firstIndex(where: { $0.id == command.id }) {
            servers[i].commands[j] = command
        } else {
            servers[i].commands.append(command)
        }
    }

    func deleteCommand(_ commandID: UUID, serverID: UUID) {
        guard let i = servers.firstIndex(where: { $0.id == serverID }) else { return }
        servers[i].commands.removeAll { $0.id == commandID }
    }

    func upsertSnippet(_ snippet: Snippet) {
        if let index = snippets.firstIndex(where: { $0.id == snippet.id }) {
            snippets[index] = snippet
        } else {
            snippets.insert(snippet, at: 0)
        }
    }

    func deleteSnippet(_ id: UUID) {
        snippets.removeAll { $0.id == id }
    }

    private func saveSnippets() {
        if let data = try? JSONEncoder().encode(snippets) {
            UserDefaults.standard.set(data, forKey: snippetsKey)
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(servers) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Importa el servidor guardado por la versión 1 de la app.
    private func migrateLegacy() {
        let defaults = UserDefaults.standard
        guard let host = defaults.string(forKey: "host"), !host.isEmpty else { return }
        let user = defaults.string(forKey: "username") ?? "root"
        var profile = ServerProfile(name: "Mi VPS", host: host)
        profile.port = Int(defaults.string(forKey: "port") ?? "22") ?? 22
        profile.username = user
        profile.startPath = defaults.string(forKey: "startPath") ?? ""
        if let password = Keychain.load(account: "\(user)@\(host)") {
            Keychain.save(password, account: profile.id.uuidString)
        }
        servers = [profile]
    }
}
