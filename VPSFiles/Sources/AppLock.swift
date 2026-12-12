import SwiftUI
import LocalAuthentication

/// Bloqueo de la app con Face ID / Touch ID / código del iPhone.
@MainActor
final class AppLock: ObservableObject {
    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.key) }
    }
    @Published private(set) var locked: Bool
    @Published private(set) var authenticating = false

    private static let key = "appLockEnabled"

    init() {
        let isOn = UserDefaults.standard.bool(forKey: Self.key)
        enabled = isOn
        locked = isOn
    }

    static var methodName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "el código del iPhone"
        }
    }

    static var methodIcon: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        default: return "lock.fill"
        }
    }

    func lockIfEnabled() {
        if enabled { locked = true }
    }

    func unlock() {
        guard enabled else {
            locked = false
            return
        }
        guard !authenticating else { return }

        let context = LAContext()
        context.localizedCancelTitle = "Cancelar"
        var error: NSError?
        // Biometría con respaldo del código del iPhone.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // El iPhone no tiene código configurado: no bloquear para no dejar fuera al usuario.
            locked = false
            return
        }

        authenticating = true
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Desbloquea VPS Files") { success, _ in
            Task { @MainActor in
                self.authenticating = false
                if success { self.locked = false }
            }
        }
    }
}

struct LockScreen: View {
    @EnvironmentObject private var lock: AppLock

    var body: some View {
        ZStack {
            AppBackground()
            VStack(spacing: 22) {
                Image("Logo")
                    .resizable()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: Theme.accent.opacity(0.5), radius: 18)
                VStack(spacing: 6) {
                    Text("VPS Files está bloqueado").font(.title3.bold())
                    Text("Desbloquea con \(AppLock.methodName) para continuar.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button {
                    lock.unlock()
                } label: {
                    Label("Desbloquear", systemImage: AppLock.methodIcon)
                        .font(.headline)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(lock.authenticating)
            }
            .padding()
        }
        .onAppear { lock.unlock() }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var lock: AppLock
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $lock.enabled) {
                        Label("Bloquear con \(AppLock.methodName)", systemImage: AppLock.methodIcon)
                    }
                } header: {
                    Text("Seguridad")
                } footer: {
                    Text("Pide \(AppLock.methodName) al abrir la app y al volver a ella. Si pierdes el iPhone, nadie podrá ver tus servidores ni usar tus contraseñas.")
                }

                Section {
                    LabeledContent("Versión", value: "2.2")
                } footer: {
                    Text("Las contraseñas se guardan cifradas en el Llavero de este iPhone y nunca dentro del código de la app.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
    }
}
