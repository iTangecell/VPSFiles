import SwiftUI

enum Theme {
    static let bgTop = Color(hex: 0x0A0F2E)
    static let bgBottom = Color(hex: 0x1C1255)
    static let accent = Color(hex: 0x22D3EE)

    static let palettes: [[Color]] = [
        [Color(hex: 0x22D3EE), Color(hex: 0x6366F1)],
        [Color(hex: 0xF97316), Color(hex: 0xEC4899)],
        [Color(hex: 0x4ADE80), Color(hex: 0x0EA5E9)],
        [Color(hex: 0xA78BFA), Color(hex: 0xEC4899)],
        [Color(hex: 0xFBBF24), Color(hex: 0xF97316)],
        [Color(hex: 0x94A3B8), Color(hex: 0x475569)],
    ]

    static func palette(_ index: Int) -> [Color] {
        let n = palettes.count
        return palettes[((index % n) + n) % n]
    }

    static func gradient(_ index: Int) -> LinearGradient {
        LinearGradient(colors: palette(index), startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

struct AppBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.bgTop, Theme.bgBottom], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Theme.accent.opacity(0.18), .clear],
                           center: .topLeading, startRadius: 10, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

struct GlassCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

extension View {
    func glassCard() -> some View { modifier(GlassCard()) }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Convierte errores técnicos en mensajes entendibles.
func errorMessage(_ error: Error) -> String {
    if let localized = error as? LocalizedError, let text = localized.errorDescription {
        return text
    }
    let text = String(describing: error)
    let lower = text.lowercased()
    if lower.contains("closed channel") || lower.contains("eof") {
        return "Se perdió la conexión con el servidor. Toca el nombre del servidor y elige «Reconectar»."
    }
    if lower.contains("auth") {
        return "Usuario o contraseña incorrectos, o el servidor no permite entrar con contraseña."
    }
    if lower.contains("refused") {
        return "El servidor rechazó la conexión. Revisa el puerto."
    }
    if lower.contains("timeout") || lower.contains("timed out") || lower.contains("unreachable") || lower.contains("resolve") {
        return "No se pudo alcanzar el servidor. Revisa la IP o el dominio y tu conexión."
    }
    return text
}
