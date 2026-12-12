import Foundation
import Citadel
import NIOCore

struct RemoteItem: Identifiable, Hashable {
    let name: String
    let path: String
    let isDirectory: Bool
    let isSymlink: Bool
    let size: UInt64?

    var id: String { path }
    var isHidden: Bool { name.hasPrefix(".") }
    var fileExtension: String { (name as NSString).pathExtension.lowercased() }

    private static let textExtensions: Set<String> = [
        "txt", "md", "log", "csv", "json", "yml", "yaml", "conf", "cfg", "ini", "toml", "env",
        "sh", "bash", "zsh", "py", "js", "mjs", "ts", "php", "html", "htm", "css", "xml", "sql",
        "service", "rb", "go", "rs", "c", "h", "cpp", "swift", "java", "properties", "list", "lua", "vue",
    ]
    private static let textNames: Set<String> = [
        "dockerfile", "makefile", ".env", "hosts", ".bashrc", ".profile", ".zshrc",
        "authorized_keys", "crontab", ".gitignore", ".htaccess", "readme",
    ]

    /// Archivos que se pueden abrir en el editor (texto y de tamaño razonable).
    var isEditableText: Bool {
        guard !isDirectory else { return false }
        if let size, size > 2_000_000 { return false }
        return Self.textExtensions.contains(fileExtension) || Self.textNames.contains(name.lowercased())
    }
}

struct CommandResult: Identifiable {
    let id = UUID()
    let command: String
    let directory: String?
    let output: String
    let exitCode: Int?
    let date = Date()

    var succeeded: Bool { exitCode == 0 }
}

struct TransferState: Equatable {
    var title: String
    var progress: Double
}

enum SessionError: LocalizedError {
    case notConnected
    case message(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: return "No hay conexión con el servidor."
        case .message(let text): return text
        }
    }
}

/// Conexión SSH activa: archivos por SFTP y ejecución de comandos.
/// Si la conexión se cae (por ejemplo, al volver de segundo plano), se reconecta sola y reintenta.
@MainActor
final class SSHSession: ObservableObject {
    @Published private(set) var profile: ServerProfile?
    @Published private(set) var startPath = "/"
    @Published private(set) var isReconnecting = false
    @Published var transfer: TransferState?
    /// Mensaje para mostrar en la lista de servidores después de desconectar.
    @Published var notice: String?

    private var client: SSHClient?
    private var sftp: SFTPClient?

    /// Datos de la conexión actual, solo en memoria, para poder reconectar.
    private var lastProfile: ServerProfile?
    private var lastPassword: String?

    var isConnected: Bool { profile != nil }

    private static let chunkSize = 64 * 1024
    private static let exitMarker = "__VPSFILES_EXIT__"

    static let statusScript = #"""
    echo "os=$(. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME")"
    echo "up=$(uptime -p 2>/dev/null | sed 's/^up //')"
    echo "load=$(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null)"
    echo "mem=$(free -m 2>/dev/null | awk '/^Mem:/ {printf "%d / %d MB", $3, $2}')"
    echo "disk=$(df -h / 2>/dev/null | awk 'NR==2 {print $3 " / " $2 " (" $5 ")"}')"
    """#

    // MARK: Conexión

    func connect(to profile: ServerProfile, password: String) async throws {
        let client = try await SSHClient.connect(
            host: profile.host.trimmed,
            port: profile.port,
            authenticationMethod: .passwordBased(username: profile.username, password: password),
            hostKeyValidator: .acceptAnything(),
            reconnect: .never
        )
        let sftp: SFTPClient
        do {
            sftp = try await client.openSFTP()
        } catch {
            try? await client.close()
            throw error
        }

        var start = profile.startPath.trimmed
        if start.isEmpty {
            start = (try? await sftp.getRealPath(atPath: ".")) ?? "/"
        }

        self.client = client
        self.sftp = sftp
        self.lastProfile = profile
        self.lastPassword = password
        if self.startPath != start { self.startPath = start }
        if self.profile?.id != profile.id || self.profile == nil { self.profile = profile }
    }

    /// Desconexión pedida por el usuario: olvida los datos y vuelve a la lista.
    func disconnect() async {
        lastProfile = nil
        lastPassword = nil
        await closeConnection()
        transfer = nil
        profile = nil
    }

    /// Cierra la conexión actual y abre una nueva con el mismo servidor, sin salir de la pantalla.
    func reconnect() async throws {
        guard let profile = lastProfile, let password = lastPassword else {
            throw SessionError.message("No hay datos para reconectar. Vuelve a entrar desde la lista de servidores.")
        }
        isReconnecting = true
        defer { isReconnecting = false }
        await closeConnection()
        try await connect(to: profile, password: password)
    }

    /// Comprueba la conexión (por ejemplo, al volver a la app) y reconecta si se cayó.
    func checkConnection() async {
        guard isConnected, !isReconnecting else { return }
        _ = try? await run("true")
    }

    private func closeConnection() async {
        let oldSFTP = sftp
        let oldClient = client
        sftp = nil
        client = nil
        try? await oldSFTP?.close()
        try? await oldClient?.close()
    }

    private static func isConnectionLost(_ error: Error) -> Bool {
        if case SessionError.notConnected = error { return true }
        let text = String(describing: error).lowercased()
        return text.contains("closed") || text.contains("eof") || text.contains("reset")
            || text.contains("broken pipe") || text.contains("not connected") || text.contains("inactive")
    }

    /// Ejecuta la operación; si falla porque la conexión se cayó, reconecta y la reintenta una vez.
    private func withReconnect<T>(_ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch {
            guard lastPassword != nil, Self.isConnectionLost(error) else { throw error }
            try await reconnect()
            return try await operation()
        }
    }

    private func requireSFTP() throws -> SFTPClient {
        guard let sftp else { throw SessionError.notConnected }
        return sftp
    }

    // MARK: Archivos

    func list(_ path: String) async throws -> [RemoteItem] {
        try await withReconnect { try await self.listNow(path) }
    }

    private func listNow(_ path: String) async throws -> [RemoteItem] {
        let sftp = try requireSFTP()
        let names = try await sftp.listDirectory(atPath: path)
        var items: [RemoteItem] = []
        for name in names {
            for component in name.components {
                let filename = component.filename
                if filename == "." || filename == ".." { continue }

                let fileType = component.attributes.permissions.map { $0 & 0o170000 }
                let isLink = fileType == 0o120000 || (fileType == nil && component.longname.hasPrefix("l"))
                var isDir = fileType == 0o040000 || (fileType == nil && component.longname.hasPrefix("d"))
                let fullPath = Self.join(path, filename)

                if isLink, let target = try? await sftp.getAttributes(at: fullPath),
                   let perms = target.permissions {
                    isDir = (perms & 0o170000) == 0o040000
                }

                items.append(RemoteItem(
                    name: filename,
                    path: fullPath,
                    isDirectory: isDir,
                    isSymlink: isLink,
                    size: component.attributes.size
                ))
            }
        }
        return items
    }

    /// Descarga a "Archivos > En mi iPhone > VPS Files" y devuelve la ruta local.
    func download(_ item: RemoteItem) async throws -> URL {
        transfer = TransferState(title: "Descargando \(item.name)", progress: 0)
        defer { transfer = nil }
        return try await withReconnect { try await self.downloadNow(item) }
    }

    private func downloadNow(_ item: RemoteItem) async throws -> URL {
        let sftp = try requireSFTP()
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let destination = docs.appendingPathComponent(item.name)
        try? FileManager.default.removeItem(at: destination)

        let file = try await sftp.openFile(filePath: item.path, flags: .read)
        do {
            let total = item.size ?? 0
            if total > 0 {
                FileManager.default.createFile(atPath: destination.path, contents: nil)
                let handle = try FileHandle(forWritingTo: destination)
                defer { try? handle.close() }
                var offset: UInt64 = 0
                while offset < total {
                    let chunk = try await file.read(from: offset, length: UInt32(Self.chunkSize))
                    if chunk.readableBytes == 0 { break }
                    try handle.write(contentsOf: Data(chunk.readableBytesView))
                    offset += UInt64(chunk.readableBytes)
                    transfer?.progress = min(1, Double(offset) / Double(total))
                }
            } else {
                let buffer = try await file.readAll()
                try Data(buffer.readableBytesView).write(to: destination)
            }
        } catch {
            try? await file.close()
            throw error
        }
        try await file.close()
        return destination
    }

    func upload(localURL: URL, toDirectory directory: String) async throws {
        let accessing = localURL.startAccessingSecurityScopedResource()
        defer { if accessing { localURL.stopAccessingSecurityScopedResource() } }

        let name = localURL.lastPathComponent
        transfer = TransferState(title: "Subiendo \(name)", progress: 0)
        defer { transfer = nil }

        try await withReconnect {
            try await self.writeFile(from: localURL, to: Self.join(directory, name)) { progress in
                self.transfer?.progress = progress
            }
        }
    }

    /// Sube una carpeta completa (con subcarpetas) dentro de `remoteParent`.
    func uploadDirectory(localURL: URL, toDirectory remoteParent: String) async throws {
        let accessing = localURL.startAccessingSecurityScopedResource()
        defer { if accessing { localURL.stopAccessingSecurityScopedResource() } }

        let folderName = localURL.lastPathComponent
        let remoteBase = Self.join(remoteParent, folderName)
        let localBase = localURL.standardizedFileURL.path

        let scan = Self.scanFolder(localURL, localBase: localBase, remoteBase: remoteBase)
        let directories = scan.directories
        let files = scan.files

        transfer = TransferState(title: "Creando \(folderName)", progress: 0)
        defer { transfer = nil }

        try await withReconnect { () async throws -> Void in
            let sftp = try self.requireSFTP()
            try? await sftp.createDirectory(atPath: remoteBase)
            for directory in directories.sorted(by: { $0.count < $1.count }) {
                try? await sftp.createDirectory(atPath: directory)
            }
        }

        let total = Double(max(files.count, 1))
        for (index, file) in files.enumerated() {
            transfer = TransferState(title: "Subiendo \(folderName) (\(index + 1)/\(files.count))",
                                     progress: Double(index) / total)
            try await withReconnect {
                try await self.writeFile(from: file.local, to: file.remote) { progress in
                    self.transfer?.progress = (Double(index) + progress) / total
                }
            }
        }
    }

    /// Recorre la carpeta local (fuera del contexto asíncrono) y arma las rutas remotas.
    nonisolated private static func scanFolder(_ folder: URL, localBase: String, remoteBase: String)
        -> (directories: [String], files: [(local: URL, remote: String)]) {
        var directories: [String] = []
        var files: [(local: URL, remote: String)] = []
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return (directories, files)
        }
        while let url = enumerator.nextObject() as? URL {
            let fullPath = url.standardizedFileURL.path
            guard fullPath.hasPrefix(localBase) else { continue }
            var relative = String(fullPath.dropFirst(localBase.count))
            while relative.hasPrefix("/") { relative.removeFirst() }
            guard !relative.isEmpty else { continue }

            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let remotePath = join(remoteBase, relative)
            if isDir {
                directories.append(remotePath)
            } else {
                files.append((url, remotePath))
            }
        }
        return (directories, files)
    }

    private func writeFile(from localURL: URL, to remotePath: String,
                           progress: ((Double) -> Void)? = nil) async throws {
        let sftp = try requireSFTP()
        let total = (try? localURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let handle = try FileHandle(forReadingFrom: localURL)
        defer { try? handle.close() }

        let file = try await sftp.openFile(filePath: remotePath, flags: [.write, .create, .truncate])
        do {
            var offset: UInt64 = 0
            while let data = try handle.read(upToCount: Self.chunkSize), !data.isEmpty {
                try await file.write(ByteBuffer(bytes: data), at: offset)
                offset += UInt64(data.count)
                if total > 0 {
                    progress?(min(1, Double(offset) / Double(total)))
                }
            }
        } catch {
            try? await file.close()
            throw error
        }
        try await file.close()
    }

    // MARK: Editor de texto

    func readText(_ item: RemoteItem) async throws -> String {
        try await withReconnect { () async throws -> String in
            let sftp = try self.requireSFTP()
            let file = try await sftp.openFile(filePath: item.path, flags: .read)
            let buffer: ByteBuffer
            do {
                buffer = try await file.readAll()
            } catch {
                try? await file.close()
                throw error
            }
            try await file.close()
            guard let text = String(data: Data(buffer.readableBytesView), encoding: .utf8) else {
                throw SessionError.message("El archivo no es texto UTF-8, no se puede editar aquí.")
            }
            return text
        }
    }

    func writeText(_ text: String, to path: String) async throws {
        try await withReconnect { () async throws -> Void in
            let sftp = try self.requireSFTP()
            let file = try await sftp.openFile(filePath: path, flags: [.write, .create, .truncate])
            do {
                try await file.write(ByteBuffer(bytes: Array(text.utf8)), at: 0)
            } catch {
                try? await file.close()
                throw error
            }
            try await file.close()
        }
    }

    // MARK: Operaciones

    func createFolder(named name: String, in directory: String) async throws {
        try await withReconnect {
            try await self.requireSFTP().createDirectory(atPath: Self.join(directory, name))
        }
    }

    func rename(_ item: RemoteItem, to newName: String) async throws {
        let parent = (item.path as NSString).deletingLastPathComponent
        try await withReconnect {
            try await self.requireSFTP().rename(at: item.path, to: Self.join(parent, newName))
        }
    }

    func delete(_ item: RemoteItem) async throws {
        if item.isDirectory && !item.isSymlink {
            guard item.path.count > 1, item.path != "/" else {
                throw SessionError.message("No se puede borrar la carpeta raíz.")
            }
            let result = try await run("rm -rf -- \(Self.quote(item.path))")
            if result.exitCode != 0 {
                throw SessionError.message(result.output.isEmpty ? "No se pudo borrar la carpeta." : result.output)
            }
        } else {
            try await withReconnect {
                try await self.requireSFTP().remove(at: item.path)
            }
        }
    }

    // MARK: Comandos

    /// Ejecuta un comando y devuelve su salida (stdout + stderr) y el código de salida.
    func run(_ command: String, asRoot: Bool = false, in directory: String? = nil) async throws -> CommandResult {
        try await withReconnect { try await self.runNow(command, asRoot: asRoot, in: directory) }
    }

    private func runNow(_ command: String, asRoot: Bool, in directory: String?) async throws -> CommandResult {
        guard let client else { throw SessionError.notConnected }

        var body = asRoot ? Self.elevated(command) : command
        if let directory, !directory.isEmpty {
            body = "cd \(Self.quote(directory)) && { \(body)\n}"
        }
        let script = "{ \(body)\n} 2>&1; printf '\\n\(Self.exitMarker)%s' \"$?\""

        let buffer = try await client.executeCommand("sh -c \(Self.quote(script))", maxResponseSize: 4_000_000)
        var text = String(buffer: buffer)
        var code: Int?
        if let range = text.range(of: "\n" + Self.exitMarker, options: .backwards) {
            code = Int(String(text[range.upperBound...]).trimmed)
            text = String(text[..<range.lowerBound])
        }
        while text.hasSuffix("\n") { text.removeLast() }
        return CommandResult(command: command, directory: directory, output: text, exitCode: code)
    }

    /// Para reiniciar/apagar: deja el comando corriendo en segundo plano y desconecta.
    func runDisconnecting(_ command: String, asRoot: Bool) async throws {
        let serverName = profile?.displayName ?? "el servidor"
        let delayed = Self.quote("sleep 2; " + command)
        let noPermission = "echo 'Sin permisos: necesitas entrar como root o tener sudo sin contraseña.'"
        let script: String
        if asRoot {
            script = "if [ \"$(id -u)\" = 0 ]; then nohup sh -c \(delayed) >/dev/null 2>&1 & echo OK_SCHEDULED; "
                + "elif sudo -n true 2>/dev/null; then nohup sudo -n sh -c \(delayed) >/dev/null 2>&1 & echo OK_SCHEDULED; "
                + "else \(noPermission); fi"
        } else {
            script = "nohup sh -c \(delayed) >/dev/null 2>&1 & echo OK_SCHEDULED"
        }

        let result = try await run(script)
        guard result.output.contains("OK_SCHEDULED") else {
            throw SessionError.message(result.output.isEmpty ? "No se pudo ejecutar el comando." : result.output)
        }
        notice = "Se envió «\(command)» a \(serverName). Si fue un reinicio, espera alrededor de un minuto antes de volver a conectarte."
        await disconnect()
    }

    // MARK: Utilidades

    private static func elevated(_ command: String) -> String {
        let quoted = quote(command)
        return "if [ \"$(id -u)\" = 0 ]; then sh -c \(quoted); "
            + "elif sudo -n true 2>/dev/null; then sudo -n sh -c \(quoted); "
            + "else echo 'Sin permisos: necesitas entrar como root o tener sudo sin contraseña.'; (exit 126); fi"
    }

    nonisolated static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    nonisolated static func join(_ directory: String, _ name: String) -> String {
        directory.hasSuffix("/") ? directory + name : directory + "/" + name
    }
}
