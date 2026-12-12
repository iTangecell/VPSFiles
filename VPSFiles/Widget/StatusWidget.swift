import WidgetKit
import SwiftUI
import AppIntents
import Network

// MARK: - Configuración (lo que eliges al editar el widget)

struct ServerWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Servidor a revisar"

    @Parameter(title: "Nombre", default: "Mi VPS")
    var name: String

    @Parameter(title: "IP o dominio", default: "")
    var host: String

    @Parameter(title: "Puerto", default: 22)
    var port: Int
}

// MARK: - Datos

struct StatusEntry: TimelineEntry {
    let date: Date
    let name: String
    let host: String
    let port: Int
    /// Milisegundos en responder; nil = no respondió.
    let latency: Int?
    let configured: Bool

    var isOnline: Bool { latency != nil }

    static let sample = StatusEntry(date: Date(), name: "Mi VPS", host: "203.0.113.10", port: 22,
                                    latency: 42, configured: true)
}

/// Revisa si el puerto del servidor acepta conexiones (no usa contraseña).
enum Reachability {
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }

    static func check(host: String, port: Int, timeout: TimeInterval = 6) async -> Int? {
        guard port > 0, port < 65536, let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return nil }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        let start = Date()
        let once = Once()
        let queue = DispatchQueue(label: "vpsfiles.widget.reachability")

        return await withCheckedContinuation { (continuation: CheckedContinuation<Int?, Never>) in
            let finish: @Sendable (Int?) -> Void = { value in
                guard once.claim() else { return }
                connection.cancel()
                continuation.resume(returning: value)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(max(1, Int(Date().timeIntervalSince(start) * 1000)))
                case .failed, .waiting:
                    finish(nil)
                case .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                finish(nil)
            }
        }
    }
}

struct StatusProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry.sample
    }

    func snapshot(for configuration: ServerWidgetIntent, in context: Context) async -> StatusEntry {
        if context.isPreview { return StatusEntry.sample }
        return await makeEntry(configuration)
    }

    func timeline(for configuration: ServerWidgetIntent, in context: Context) async -> Timeline<StatusEntry> {
        let entry = await makeEntry(configuration)
        let next = Date().addingTimeInterval(15 * 60)
        return Timeline(entries: [entry], policy: .after(next))
    }

    private func makeEntry(_ configuration: ServerWidgetIntent) async -> StatusEntry {
        let host = configuration.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = configuration.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            return StatusEntry(date: Date(), name: name.isEmpty ? "Mi VPS" : name, host: "",
                               port: configuration.port, latency: nil, configured: false)
        }
        let latency = await Reachability.check(host: host, port: configuration.port)
        return StatusEntry(date: Date(), name: name.isEmpty ? host : name, host: host,
                           port: configuration.port, latency: latency, configured: true)
    }
}

// MARK: - Diseño

extension Color {
    init(widgetHex hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

private let widgetOnline = Color(widgetHex: 0x4ADE80)
private let widgetOffline = Color(widgetHex: 0xF87171)
private let widgetNeutral = Color(widgetHex: 0x94A3B8)
private let widgetAccent = Color(widgetHex: 0x22D3EE)

struct StatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StatusEntry

    private var stateColor: Color {
        guard entry.configured else { return widgetNeutral }
        return entry.isOnline ? widgetOnline : widgetOffline
    }

    private var stateText: String {
        guard entry.configured else { return "Sin configurar" }
        return entry.isOnline ? "En línea" : "Sin respuesta"
    }

    private var detailText: String {
        guard entry.configured else { return "Mantén presionado › Editar widget" }
        if let latency = entry.latency { return "\(latency) ms" }
        return "Puerto \(entry.port) cerrado"
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            circular
        case .accessoryRectangular:
            rectangular
        case .systemMedium:
            medium
        default:
            small
        }
    }

    private var background: some View {
        LinearGradient(colors: [Color(widgetHex: 0x0A0F2E), Color(widgetHex: 0x1C1255)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var statusDot: some View {
        ZStack {
            Circle().fill(stateColor.opacity(0.25)).frame(width: 26, height: 26)
            Circle().fill(stateColor).frame(width: 12, height: 12)
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "server.rack")
                    .font(.headline)
                    .foregroundStyle(widgetAccent)
                Spacer()
                statusDot
            }
            Spacer(minLength: 0)
            Text(entry.name)
                .font(.headline)
                .foregroundStyle(Color.white)
                .lineLimit(1)
            Text(stateText)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(stateColor)
            Text(detailText)
                .font(.caption2)
                .foregroundStyle(Color.white.opacity(0.6))
                .lineLimit(2)
            Text(entry.date, style: .time)
                .font(.caption2)
                .foregroundStyle(Color.white.opacity(0.45))
        }
        .containerBackground(for: .widget) { background }
    }

    private var medium: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "server.rack")
                        .foregroundStyle(widgetAccent)
                    Text(entry.name)
                        .font(.headline)
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                }
                Text(entry.configured ? "\(entry.host):\(entry.port)" : "Toca y mantén para configurar")
                    .font(.caption.monospaced())
                    .foregroundStyle(Color.white.opacity(0.6))
                    .lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Text("Revisado a las")
                    Text(entry.date, style: .time)
                }
                .font(.caption2)
                .foregroundStyle(Color.white.opacity(0.45))
            }
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                statusDot.scaleEffect(1.6)
                    .padding(.bottom, 6)
                Text(stateText)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(stateColor)
                Text(detailText)
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.6))
                    .multilineTextAlignment(.center)
            }
            .frame(width: 110)
        }
        .containerBackground(for: .widget) { background }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: entry.isOnline ? "checkmark.circle.fill" : "xmark.octagon.fill")
                Text(entry.name).font(.headline).lineLimit(1)
            }
            Text(stateText).font(.caption)
            Text(detailText).font(.caption2).lineLimit(1)
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                Image(systemName: "server.rack").font(.caption)
                Image(systemName: entry.isOnline ? "checkmark" : "xmark")
                    .font(.caption.weight(.bold))
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }
}

// MARK: - Widget

struct ServerStatusWidget: Widget {
    let kind = "ServerStatusWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: ServerWidgetIntent.self, provider: StatusProvider()) { entry in
            StatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Estado del VPS")
        .description("Muestra si tu servidor está en línea y cuánto tarda en responder.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

@main
struct VPSFilesWidgets: WidgetBundle {
    var body: some Widget {
        ServerStatusWidget()
    }
}
