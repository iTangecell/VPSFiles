import SwiftUI

struct ConnectView: View {
    @EnvironmentObject private var service: SFTPService

    @AppStorage("host") private var host = ""
    @AppStorage("port") private var port = "22"
    @AppStorage("username") private var username = "root"
    @AppStorage("startPath") private var startPath = ""
    @AppStorage("remember") private var remember = true
    @State private var password = ""

    @State private var isConnecting = false
    @State private var errorText: String?

    private var keychainAccount: String { "\(username)@\(host)" }

    var body: some View {
        NavigationStack {
            Form {
                Section("Servidor") {
                    TextField("IP o dominio", text: $host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Puerto", text: $port)
                        .keyboardType(.numberPad)
                }
                Section("Usuario") {
                    TextField("Usuario", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Contraseña", text: $password)
                    Toggle("Recordar contraseña", isOn: $remember)
                }
                Section("Carpeta inicial (opcional)") {
                    TextField(defaultPath, text: $startPath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let errorText {
                    Section { Text(errorText).foregroundStyle(.red) }
                }
                Section {
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack {
                            Text("Conectar")
                            Spacer()
                            if isConnecting { ProgressView() }
                        }
                    }
                    .disabled(host.isEmpty || username.isEmpty || password.isEmpty || isConnecting)
                }
            }
            .navigationTitle("VPS Files")
            .onAppear {
                if password.isEmpty, let saved = Keychain.load(account: keychainAccount) {
                    password = saved
                }
            }
        }
    }

    private var defaultPath: String {
        username == "root" ? "/root" : "/home/\(username)"
    }

    private func connect() async {
        isConnecting = true
        errorText = nil
        defer { isConnecting = false }
        do {
            let path = startPath.isEmpty ? defaultPath : startPath
            try await service.connect(
                host: host.trimmingCharacters(in: .whitespaces),
                port: Int(port) ?? 22,
                username: username,
                password: password,
                startPath: path
            )
            if remember {
                Keychain.save(password, account: keychainAccount)
            } else {
                Keychain.delete(account: keychainAccount)
            }
        } catch {
            errorText = "No se pudo conectar: \(error.localizedDescription)"
        }
    }
}
