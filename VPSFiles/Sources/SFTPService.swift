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
@MainActor
final class SSHSession: ObservableObject {
    @Published private(set) var profile: ServerProfile?
    @Published private(set) var startPath = "/"
    @Published var transfer: TransferState?
    /// Mensaje para mostrar en la lista de servidores después de desconectar.
    @Published var notice: String?

    private var client: SSHClient?
    private var sftp: SFTPClient?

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
        self.startPath = start
        self.profile = profile
    }

    func disconnect() async {
        let oldSFTP = sftp
        let oldClient = client
        sftp = nil
        client = nil
        transfer = nil
        profile = nil
        try? await oldSFTP?.close()
        try? await oldClient?.close()
    }

    private func requireSFTP() throws -> SFTPClient {
        guard let sftp else { throw SessionError.notConnected }
        return sftp
    }

    // MARK: Archivos

    func list(_ path: String) async throws -> [RemoteItem] {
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
        let sftp = try requireSFTP()
        transfer = TransferState(title: "Descargando \(item.name)", progress: 0)
        defer { transfer = nil }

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
        let sftp = try requireSFTP()
        let accessing = localURL.startAccessingSecurityScopedResource()
        defer { if accessing { localURL.stopAccessingSecurityScopedResource() } }

        let name = localURL.lastPathComponent
        transfer = TransferState(title: "Subiendo \(name)", progress: 0)
        defer { transfer = nil }

        let total = (try? localURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let handle = try FileHandle(forReadingFrom: localURL)
        defer { try? handle.close() }

        let file = try await sftp.openFile(filePath: Self.join(directory, name),
                                           flags: [.write, .create, .truncate])
        do {
            var offset: UInt64 = 0
            while let data = try handle.read(upToCount: Self.chunkSize), !data.isEmpty {
                try await file.write(ByteBuffer(bytes: data), at: offset)
                offset += UInt64(data.count)
                if total > 0 {
                    transfer?.progress = min(1, Double(offset) / Double(total))
                }
            }
        } catch {
            try? await file.close()
            throw error
        }
        try await file.close()
    }

    func createFolder(named name: String, in directory: String) async throws {
        try await requireSFTP().createDirectory(atPath: Self.join(directory, name))
    }

    func rename(_ item: RemoteItem, to newName: String) async throws {
        let parent = (item.path as NSString).deletingLastPathComponent
        try await requireSFTP().rename(at: item.path, to: Self.join(parent, newName))
    }

    func delete(_ item: RemoteItem) async throws {
        let sftp = try requireSFTP()
        if item.isDirectory && !item.isSymlink {
            guard item.path.count > 1, item.path != "/" else {
                throw SessionError.message("No se puede borrar la carpeta raíz.")
            }
            let result = try await run("rm -rf -- \(Self.quote(item.path))")
            if result.exitCode != 0 {
                throw SessionError.message(result.output.isEmpty ? "No se pudo borrar la carpeta." : result.output)
            }
        } else {
            try await sftp.remove(at: item.path)
        }
    }

    // MARK: Comandos

    /// Ejecuta un comando y devuelve su salida (stdout + stderr) y el código de salida.
    func run(_ command: String, asRoot: Bool = false, in directory: String? = nil) async throws -> CommandResult {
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

    static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func join(_ directory: String, _ name: String) -> String {
        directory.hasSuffix("/") ? directory + name : directory + "/" + name
    }
}
