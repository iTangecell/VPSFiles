import SwiftUI

// MARK: - Servicios (systemd)

struct ServiceUnit: Identifiable, Hashable {
    let unit: String
    let load: String
    let active: String
    let sub: String
    let description: String

    var id: String { unit }
    var name: String { unit.hasSuffix(".service") ? String(unit.dropLast(8)) : unit }

    var color: Color {
        switch active {
        case "active": return sub == "running" ? Color.green : Color(hex: 0x38BDF8)
        case "failed": return Color.red
        case "activating", "deactivating", "reloading": return Color.orange
        default: return Color.gray
        }
    }

    var stateText: String {
        switch (active, sub) {
        case ("active", "running"): return "Corriendo"
        case ("active", "exited"): return "Terminado (ok)"
        case ("active", _): return "Activo"
        case ("failed", _): return "Con falla"
        case ("activating", _): return "Iniciando"
        case ("deactivating", _): return "Deteniendo"
        default: return "Detenido"
        }
    }

    static func parse(_ output: String) -> [ServiceUnit] {
        var units: [ServiceUnit] = []
        for line in output.split(separator: "\n") {
            var tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            if tokens.first == "●" || tokens.first == "*" { tokens.removeFirst() }
            guard tokens.count >= 4, tokens[0].hasSuffix(".service") else { continue }
            let description = tokens.count > 4 ? tokens[4...].joined(separator: " ") : ""
            units.append(ServiceUnit(unit: tokens[0], load: tokens[1], active: tokens[2],
                                     sub: tokens[3], description: description))
        }
        return units
    }
}

enum ServiceFilter: String, CaseIterable, Identifiable {
    case running, failed, stopped, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .running: return "Activos"
        case .failed: return "Fallas"
        case .stopped: return "Detenidos"
        case .all: return "Todos"
        }
    }
}

struct ServicesView: View {
    @EnvironmentObject private var session: SSHSession

    @State private var units: [ServiceUnit] = []
    @State private var loading = false
    @State private var unavailable = false
    @State private var filter: ServiceFilter = .running
    @State private var search = ""
    @State private var selected: ServiceUnit?
    @State private var confirmingStop: ServiceUnit?
    @State private var workingUnit: String?
    @State private var result: CommandResult?
    @State private var logUnit: ServiceUnit?
    @State private var errorText: String?

    private var visibleUnits: [ServiceUnit] {
        var list = units
        switch filter {
        case .running: list = list.filter { $0.active == "active" }
        case .failed: list = list.filter { $0.active == "failed" }
        case .stopped: list = list.filter { $0.active == "inactive" }
        case .all: break
        }
        if !search.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(search) || $0.description.localizedCaseInsensitiveContains(search)
            }
        }
        return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var failedCount: Int { units.filter { $0.active == "failed" }.count }

    var body: some View {
        List {
            Section {
                Picker("Filtro", selection: $filter) {
                    ForEach(ServiceFilter.allCases) { option in
                        Text(option == .failed && failedCount > 0 ? "Fallas (\(failedCount))" : option.title)
                            .tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

            Section {
                ForEach(visibleUnits) { unit in
                    Button {
                        selected = unit
                    } label: {
                        ServiceRow(unit: unit, isWorking: workingUnit == unit.unit)
                    }
                    .foregroundStyle(Color.primary)
                    .listRowBackground(Color.white.opacity(0.05))
                }
            } footer: {
                if !units.isEmpty {
                    Text("Toca un servicio para iniciarlo, detenerlo, reiniciarlo o ver sus logs. Las acciones se ejecutan como administrador.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .overlay { emptyOverlay }
        .searchable(text: $search, prompt: "Buscar servicio")
        .navigationTitle("Servicios")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(loading)
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(selected?.name ?? "",
                            isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
                            titleVisibility: .visible,
                            presenting: selected) { unit in
            serviceActions(unit)
        } message: { unit in
            Text("\(unit.stateText) · \(unit.description)")
        }
        .confirmationDialog("¿Detener este servicio?",
                            isPresented: Binding(get: { confirmingStop != nil }, set: { if !$0 { confirmingStop = nil } }),
                            titleVisibility: .visible,
                            presenting: confirmingStop) { unit in
            Button("Detener \(unit.name)", role: .destructive) {
                Task { await act("stop", on: unit) }
            }
        } message: { _ in
            Text("Si es un servicio importante (como SSH o tu sitio web), dejará de funcionar hasta que lo vuelvas a iniciar.")
        }
        .sheet(item: $result) { result in
            OutputSheet(result: result)
        }
        .sheet(item: $logUnit) { unit in
            NavigationStack {
                LiveLogView(command: "journalctl -u \(SSHSession.quote(unit.unit)) -f -n 200 --no-pager",
                            asRoot: true, autoStart: true, showsCloseButton: true)
            }
            .environmentObject(session)
        }
        .alert("Error",
               isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    @ViewBuilder
    private func serviceActions(_ unit: ServiceUnit) -> some View {
        if unit.active != "active" {
            Button("Iniciar") { Task { await act("start", on: unit) } }
        }
        Button("Reiniciar") { Task { await act("restart", on: unit) } }
        if unit.active == "active" {
            Button("Detener", role: .destructive) { confirmingStop = unit }
        }
        Button("Ver estado") { Task { await showStatus(unit) } }
        Button("Ver logs en vivo") { logUnit = unit }
    }

    @ViewBuilder
    private var emptyOverlay: some View {
        if loading && units.isEmpty {
            ProgressView("Cargando servicios…")
        } else if unavailable {
            ContentUnavailableView("No disponible",
                                   systemImage: "gearshape.2",
                                   description: Text("Este servidor no usa systemd o no se pudo consultar la lista de servicios."))
        } else if !loading && visibleUnits.isEmpty {
            ContentUnavailableView("Sin servicios aquí", systemImage: "checkmark.circle",
                                   description: Text("No hay servicios en este filtro."))
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let output = try await session.run("systemctl list-units --type=service --all --no-pager --no-legend --plain")
            if output.exitCode != 0 {
                unavailable = true
                units = []
                return
            }
            unavailable = false
            units = ServiceUnit.parse(output.output)
        } catch {
            errorText = errorMessage(error)
        }
    }

    private func act(_ action: String, on unit: ServiceUnit) async {
        workingUnit = unit.unit
        defer { workingUnit = nil }
        do {
            let output = try await session.run("systemctl \(action) \(SSHSession.quote(unit.unit))", asRoot: true)
            if output.exitCode != 0 {
                errorText = output.output.isEmpty ? "No se pudo completar la acción." : output.output
            }
        } catch {
            errorText = errorMessage(error)
        }
        await load()
    }

    private func showStatus(_ unit: ServiceUnit) async {
        workingUnit = unit.unit
        defer { workingUnit = nil }
        do {
            result = try await session.run("systemctl status \(SSHSession.quote(unit.unit)) --no-pager -l -n 30", asRoot: true)
        } catch {
            errorText = errorMessage(error)
        }
    }
}

struct ServiceRow: View {
    let unit: ServiceUnit
    let isWorking: Bool

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(unit.color.opacity(0.18)).frame(width: 34, height: 34)
                if isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Circle().fill(unit.color).frame(width: 10, height: 10)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(unit.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(unit.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(unit.stateText)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(unit.color)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Docker

struct DockerContainer: Identifiable, Hashable {
    let containerID: String
    let name: String
    let image: String
    let state: String
    let status: String

    var id: String { containerID }
    var isRunning: Bool { state == "running" }

    var color: Color {
        switch state {
        case "running": return Color.green
        case "restarting": return Color.orange
        case "paused": return Color.yellow
        case "dead": return Color.red
        default: return Color.gray
        }
    }

    var stateText: String {
        switch state {
        case "running": return "Corriendo"
        case "restarting": return "Reiniciando"
        case "paused": return "En pausa"
        case "created": return "Creado"
        case "dead": return "Muerto"
        default: return "Detenido"
        }
    }

    static func parse(_ output: String) -> [DockerContainer] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 5 else { return nil }
            return DockerContainer(containerID: parts[0], name: parts[1], image: parts[2],
                                   state: parts[3].lowercased(), status: parts[4])
        }
    }
}

struct DockerView: View {
    @EnvironmentObject private var session: SSHSession

    @State private var containers: [DockerContainer] = []
    @State private var loading = false
    @State private var useRoot = false
    @State private var missing = false
    @State private var selected: DockerContainer?
    @State private var confirmingStop: DockerContainer?
    @State private var workingID: String?
    @State private var result: CommandResult?
    @State private var logContainer: DockerContainer?
    @State private var errorText: String?

    private var runningCount: Int { containers.filter(\.isRunning).count }

    var body: some View {
        List {
            if !containers.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        summaryTile("\(runningCount)", "Corriendo", Color.green)
                        summaryTile("\(containers.count - runningCount)", "Detenidos", Color.gray)
                        summaryTile("\(containers.count)", "Total", Theme.accent)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            Section {
                ForEach(containers) { container in
                    Button {
                        selected = container
                    } label: {
                        ContainerRow(container: container, isWorking: workingID == container.containerID)
                    }
                    .foregroundStyle(Color.primary)
                    .listRowBackground(Color.white.opacity(0.05))
                }
            } footer: {
                if !containers.isEmpty {
                    Text("Toca un contenedor para iniciarlo, detenerlo, reiniciarlo o ver sus logs.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .overlay { emptyOverlay }
        .navigationTitle("Docker")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(loading)
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(selected?.name ?? "",
                            isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
                            titleVisibility: .visible,
                            presenting: selected) { container in
            containerActions(container)
        } message: { container in
            Text("\(container.image) · \(container.status)")
        }
        .confirmationDialog("¿Detener este contenedor?",
                            isPresented: Binding(get: { confirmingStop != nil }, set: { if !$0 { confirmingStop = nil } }),
                            titleVisibility: .visible,
                            presenting: confirmingStop) { container in
            Button("Detener \(container.name)", role: .destructive) {
                Task { await act("stop", on: container) }
            }
        }
        .sheet(item: $result) { result in
            OutputSheet(result: result)
        }
        .sheet(item: $logContainer) { container in
            NavigationStack {
                LiveLogView(command: "docker logs -f --tail 200 \(SSHSession.quote(container.name))",
                            asRoot: useRoot, autoStart: true, showsCloseButton: true)
            }
            .environmentObject(session)
        }
        .alert("Error",
               isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func summaryTile(_ value: String, _ title: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.bold().monospacedDigit()).foregroundStyle(color)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color.opacity(0.12)))
    }

    @ViewBuilder
    private func containerActions(_ container: DockerContainer) -> some View {
        if !container.isRunning {
            Button("Iniciar") { Task { await act("start", on: container) } }
        }
        Button("Reiniciar") { Task { await act("restart", on: container) } }
        if container.isRunning {
            Button("Detener", role: .destructive) { confirmingStop = container }
        }
        Button("Ver logs en vivo") { logContainer = container }
        Button("Uso de CPU y memoria") { Task { await showStats(container) } }
    }

    @ViewBuilder
    private var emptyOverlay: some View {
        if loading && containers.isEmpty {
            ProgressView("Cargando contenedores…")
        } else if missing {
            ContentUnavailableView("Docker no está instalado",
                                   systemImage: "shippingbox",
                                   description: Text("No se encontró el comando «docker» en este servidor."))
        } else if !loading && containers.isEmpty {
            ContentUnavailableView("Sin contenedores", systemImage: "shippingbox",
                                   description: Text("Este servidor no tiene contenedores de Docker."))
        }
    }

    /// Ejecuta un comando de docker; si falta permiso, lo reintenta como administrador.
    private func docker(_ arguments: String) async throws -> CommandResult {
        let command = "docker " + arguments
        var output = try await session.run(command, asRoot: useRoot)
        if !useRoot && output.exitCode != 0 && output.output.lowercased().contains("permission denied") {
            useRoot = true
            output = try await session.run(command, asRoot: true)
        }
        return output
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let output = try await docker("ps -a --format '{{.ID}}|{{.Names}}|{{.Image}}|{{.State}}|{{.Status}}'")
            if output.exitCode == 127 || (output.exitCode != 0 && output.output.contains("not found")) {
                missing = true
                containers = []
                return
            }
            missing = false
            if output.exitCode != 0 {
                errorText = output.output.isEmpty ? "No se pudo consultar Docker." : output.output
                return
            }
            containers = DockerContainer.parse(output.output).sorted { first, second in
                if first.isRunning != second.isRunning { return first.isRunning }
                return first.name.localizedStandardCompare(second.name) == .orderedAscending
            }
        } catch {
            errorText = errorMessage(error)
        }
    }

    private func act(_ action: String, on container: DockerContainer) async {
        workingID = container.containerID
        defer { workingID = nil }
        do {
            let output = try await docker("\(action) \(SSHSession.quote(container.name))")
            if output.exitCode != 0 {
                errorText = output.output.isEmpty ? "No se pudo completar la acción." : output.output
            }
        } catch {
            errorText = errorMessage(error)
        }
        await load()
    }

    private func showStats(_ container: DockerContainer) async {
        workingID = container.containerID
        defer { workingID = nil }
        do {
            result = try await docker("stats --no-stream \(SSHSession.quote(container.name))")
        } catch {
            errorText = errorMessage(error)
        }
    }
}

struct ContainerRow: View {
    let container: DockerContainer
    let isWorking: Bool

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(container.color.opacity(0.18))
                    .frame(width: 38, height: 38)
                if isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "shippingbox.fill")
                        .foregroundStyle(container.color)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(container.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(container.image)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(container.status)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(container.stateText)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(container.color)
        }
        .padding(.vertical, 2)
    }
}
