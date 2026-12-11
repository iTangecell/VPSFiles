import Foundation
import Citadel
import NIOCore

struct RemoteItem: Identifiable, Hashable {
    let name: String
    let path: String
    let isDirectory: Bool
    let size: UInt64?
    var id: String { path }
}

enum ServiceError: LocalizedError {
    case notConnected
    var errorDescription: String? { "No hay conexión con el servidor." }
}

@MainActor
final class SFTPService: ObservableObject {
    @Published var isConnected = false
    @Published var startPath = "/"

    private var client: SSHClient?
    private var sftp: SFTPClient?

    // MARK: Conexión

    func connect(host: String, port: Int, username: String, password: String, startPath: String) async throws {
        let client = try await SSHClient.connect(
            host: host,
            port: port,
            authenticationMethod: .passwordBased(username: username, password: password),
            hostKeyValidator: .acceptAnything(), // ver README: acepta cualquier llave del servidor
            reconnect: .never
        )
        let sftp = try await client.openSFTP()
        self.client = client
        self.sftp = sftp
        self.startPath = startPath.isEmpty ? "/" : startPath
        self.isConnected = true
    }

    func disconnect() async {
        try? await client?.close()
        client = nil
        sftp = nil
        isConnected = false
    }

    private func requireSFTP() throws -> SFTPClient {
        guard let sftp else { throw ServiceError.notConnected }
        return sftp
    }

    // MARK: Listado

    func list(_ path: String) async throws -> [RemoteItem] {
        let sftp = try requireSFTP()
        let names = try await sftp.listDirectory(atPath: path)
        var items: [RemoteItem] = []
        for name in names {
            for component in name.components {
                let filename = component.filename
                if filename == "." || filename == ".." { continue }
                let isDir: Bool
                if let perms = component.attributes.permissions {
                    isDir = (perms & 0o170000) == 0o040000
                } else {
                    isDir = component.longname.hasPrefix("d")
                }
                items.append(RemoteItem(
                    name: filename,
                    path: Self.join(path, filename),
                    isDirectory: isDir,
                    size: component.attributes.size
                ))
            }
        }
        return items.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: Descargar (queda en "En mi iPhone > VPS Files")

    func download(_ item: RemoteItem) async throws -> URL {
        let sftp = try requireSFTP()
        let file = try await sftp.openFile(filePath: item.path, flags: .read)
        let buffer = try await file.readAll()
        try await file.close()

        let data = Data(buffer.readableBytesView)
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dest = docs.appendingPathComponent(item.name)
        try? FileManager.default.removeItem(at: dest)
        try data.write(to: dest)
        return dest
    }

    // MARK: Subir

    func upload(localURL: URL, toDirectory dir: String) async throws {
        let sftp = try requireSFTP()
        let accessing = localURL.startAccessingSecurityScopedResource()
        defer { if accessing { localURL.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: localURL)
        let remotePath = Self.join(dir, localURL.lastPathComponent)
        let file = try await sftp.openFile(filePath: remotePath, flags: [.write, .create, .truncate])

        let chunkSize = 32 * 1024
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunkSize, data.count)
            try await file.write(ByteBuffer(bytes: data[offset..<end]), at: UInt64(offset))
            offset = end
        }
        try await file.close()
    }

    // MARK: Operaciones

    func createFolder(named name: String, in dir: String) async throws {
        try await requireSFTP().createDirectory(atPath: Self.join(dir, name))
    }

    func delete(_ item: RemoteItem) async throws {
        let sftp = try requireSFTP()
        if item.isDirectory {
            try await sftp.rmdir(at: item.path) // solo carpetas vacías
        } else {
            try await sftp.remove(at: item.path)
        }
    }

    func rename(_ item: RemoteItem, to newName: String) async throws {
        let parent = (item.path as NSString).deletingLastPathComponent
        try await requireSFTP().rename(at: item.path, to: Self.join(parent, newName))
    }

    static func join(_ dir: String, _ name: String) -> String {
        dir.hasSuffix("/") ? dir + name : dir + "/" + name
    }
}
