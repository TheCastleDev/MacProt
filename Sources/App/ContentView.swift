import SwiftUI

enum Panel: String, CaseIterable, Identifiable {
    case machine, versions, macproton, games, settings, log
    var id: String { rawValue }
    var label: String {
        switch self {
        case .machine: return "Máquina y EFI"
        case .versions: return "Versiones"
        case .macproton: return "MacProton / Launchers"
        case .games: return "Juegos"
        case .settings: return "Ajustes"
        case .log: return "Log"
        }
    }
    var icon: String {
        switch self {
        case .machine: return "cpu"
        case .versions: return "shippingbox"
        case .macproton: return "app.badge"
        case .games: return "gamecontroller"
        case .settings: return "gearshape"
        case .log: return "doc.text"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: ManagerModel
    @State private var panel: Panel = .machine

    var body: some View {
        NavigationSplitView {
            List(Panel.allCases, selection: $panel) { p in
                Label(p.label, systemImage: p.icon).tag(p)
            }
            .listStyle(.sidebar)
            .frame(minWidth: 210)
        } detail: {
            Group {
                switch panel {
                case .machine: MachineView()
                case .versions: VersionsView()
                case .macproton: MacProtonView()
                case .games: GamesView()
                case .settings: SettingsView()
                case .log: LogView()
                }
            }
            .frame(minWidth: 620)
        }
        .onAppear { model.load() }
        .alert("Aviso", isPresented: Binding(get: { model.warning != nil },
                                             set: { if !$0 { model.warning = nil } })) {
            Button("OK", role: .cancel) { model.warning = nil }
        } message: {
            Text(model.warning ?? "")
        }
    }
}

// MARK: - Máquina

struct MachineView: View {
    @EnvironmentObject var model: ManagerModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Hardware detectado").font(.title2).bold()

                InfoRow(label: "Equipo", value: model.machine.modelIdentifier)
                InfoRow(label: "CPU", value: model.machine.cpuModel)
                InfoRow(label: "GPU", value: "\(model.machine.gpuName) (\(model.machine.gpuDeviceID))")
                InfoRow(label: "Metal", value: model.machine.metalSupport,
                        tone: model.machine.metalSupport.lowercased().contains("metal") ? .good : .neutral)
                InfoRow(label: "NullMoth", value: "\(model.machine.nullMothVersion) — \(model.machine.nullMothKexts.joined(separator: ", "))",
                        tone: model.machine.detectedNVMTL ? .good : .bad)
                InfoRow(label: "boot-args", value: model.machine.bootArgs,
                        tone: model.machine.bootArgsOK ? .good : .warn)
                InfoRow(label: "ICD NVK", value: "\(model.machine.nvkICDPath) (API \(model.machine.nvkAPIVersion))",
                        tone: model.machine.nvkFound ? .good : .bad)
                InfoRow(label: "Plugin NVMTL", value: model.machine.metalPluginFound ? "Presente" : "No encontrado",
                        tone: model.machine.metalPluginFound ? .good : .bad)
                InfoRow(label: "Fork HighDelay", value: model.machine.forkRuntimeFound ? "Instalado" : "No instalado (MacProt no lo instala)",
                        tone: model.machine.forkRuntimeFound ? .good : .neutral)
                InfoRow(label: "EFI config", value: model.machine.efiConfigPath ?? "No leída")

                Divider()
                Text("Ruta gráfica")
                    .font(.headline)
                Text("Juego → Wine parcheado → DXVK/vkd3d → Vulkan ICD Vulkan (MoltenVK) → Metal → RTX 4070. Vía MoltenVK (Vulkan→Metal).")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Leer EFI (solo lectura, pide contraseña)") {
                        model.machine = MachineProbe.probe(allowPrivilegedPrompt: true,
                                                           settings: model.settings,
                                                           externalConfigPath: model.settings.efiConfigPath)
                        model.save()
                    }
                    Button("Volver a sondear") {
                        model.machine = MachineProbe.probe(settings: model.settings,
                                                           externalConfigPath: model.settings.efiConfigPath)
                        model.save()
                    }
                }
                Spacer()
            }
            .padding(24)
        }
    }
}

struct InfoRow: View {
    enum Tone { case good, warn, bad, neutral }
    let label: String
    let value: String
    var tone: Tone = .neutral

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: {
                    switch tone {
                    case .good: return "checkmark.circle.fill"
                    case .warn: return "exclamationmark.triangle.fill"
                    case .bad: return "xmark.circle.fill"
                    case .neutral: return "circle.fill"
                    }
                }())
                .foregroundStyle({
                    switch tone {
                    case .good: return Color.green
                    case .warn: return Color.orange
                    case .bad: return Color.red
                    case .neutral: return Color.secondary
                    }
                }())
                Text(value).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Versiones

struct VersionsView: View {
    @EnvironmentObject var model: ManagerModel

    private var selectedID: Binding<String> {
        Binding(get: { model.selectedReleaseID ?? "" },
                set: { model.selectedReleaseID = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Versiones de Proton").font(.title2).bold()
                Spacer()
                Toggle("Solo GE-Proton", isOn: $model.settings.showOnlyGE)
                    .onChange(of: model.settings.showOnlyGE) { model.save() }
            }

            Picker("Versión", selection: selectedID) {
                ForEach(model.visibleReleases) { r in
                    Text("\(r.family.label) — \(r.tag) (\(r.sizeLabel))").tag(r.id)
                }
            }
            .onChange(of: model.selectedReleaseID ?? "") { _, newID in
                if let r = model.releases.first(where: { $0.id == newID }),
                   model.versionStates[newID]?.checks.isEmpty ?? true {
                    model.check(release: r)
                }
            }

            if let r = model.selectedRelease {
                let state = model.selectedVersionState
                HStack {
                    Image(systemName: state?.overall.symbol ?? "questionmark.circle")
                        .foregroundStyle(state?.overall == .incompatible ? .red : .green)
                    Text(state?.overall.label ?? "Sin comprobar")
                    Spacer()
                    Button("Verificar parches") { model.check(release: r, force: true) }
                    Button("Descargar, parchear y compilar") { model.build(release: r) }
                        .disabled(model.busy || !(state?.overall.isGreen ?? false))
                        .buttonStyle(.borderedProminent)
                }

                if model.progress.isRunning || model.progress.finishedOK != nil {
                    ProgressView(value: model.progress.fraction)
                    Text(model.progress.detail).font(.caption).foregroundStyle(.secondary)
                }

                HStack {
                    Text("Herramienta: \(model.toolNameForSelection ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Instalar en Heroic / Steam / NotProton") {
                        model.installMacProton(release: r)
                    }
                    .disabled(model.runtimeTagInstalled(r.tag) == nil)
                    .help(model.runtimeTagInstalled(r.tag) == nil
                          ? "Compila primero este runtime" : "Registra MacProton como compatibility tool")
                }

                Divider()
                Text("Grupos de parches").font(.headline)
                List(PatchRules.all) { g in
                    let c = state?.checks[g.id]
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: c?.state.symbol ?? "questionmark.circle")
                            .foregroundStyle(c?.state == .incompatible ? .red : .green)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(g.title).bold()
                                if g.kind == .input { Tag(text: "INPUT") }
                            }
                            Text(g.summary).font(.caption).foregroundStyle(.secondary)
                            Text(c?.detail ?? "").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { model.settings.selectedGroups.contains(g.id) },
                            set: { on in
                                if on { model.settings.selectedGroups.append(g.id) }
                                else { model.settings.selectedGroups.removeAll { $0 == g.id } }
                                model.save()
                            }
                        )).labelsHidden()
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.plain)
            } else {
                Text("Cargando catálogo…").foregroundStyle(.secondary)
            }
            if let w = model.warning { Text(w).font(.caption).foregroundStyle(.orange) }
        }
        .padding(24)
    }
}

struct Tag: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.18), in: Capsule())
    }
}

// MARK: - MacProton en launchers

struct MacProtonView: View {
    @EnvironmentObject var model: ManagerModel

    private var selectedID: Binding<String> {
        Binding(get: { model.selectedReleaseID ?? "" },
                set: { model.selectedReleaseID = $0 })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("MacProton en Heroic / Steam / etc.").font(.title2).bold()
                Button("Reparar configuración de Heroic") {
                    model.repairHeroicConfigurations()
                }
                Text("La herramienta se llama «MacProton - <versión en la que se basa>». Se crea la carpeta de herramientas si no existe; no se tocan EFI, NVRAM ni el driver.")
                    .font(.caption).foregroundStyle(.secondary)

                GroupBox("Millennium · Compatibilidad en Steam") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Usa la biblioteca y Propiedades nativas de Steam. Habilita juegos Windows y muestra la página Compatibilidad integrada que Steam oculta en macOS. MacProt guarda backups de sp.js, steam_dev.cfg y del plugin previo para poder restaurarlos.")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Label(model.millenniumPluginInstalled ? "Plugin detectado" : "Plugin no instalado",
                                  systemImage: model.millenniumPluginInstalled ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(model.millenniumPluginInstalled ? .green : .secondary)
                            Spacer()
                            Button(model.millenniumPluginInstalled ? "Quitar / restaurar backup" : "Instalar plugin") {
                                if model.millenniumPluginInstalled { model.removeMillenniumPlugin() }
                                else { model.installMillenniumPlugin() }
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Comprobar") { model.refreshMillenniumPluginState() }
                        }
                        Text("Al activar Windows, Steam puede descargar la versión Windows de juegos que también tienen versión Mac; los juegos solo para Mac pueden dejar de actualizarse hasta desactivar esta opción. Al pulsar Instalar, Steam abre su diálogo normal de descarga.")
                            .font(.caption2).foregroundStyle(.orange)
                    }.padding(6)
                }

                Picker("Versión base", selection: selectedID) {
                    ForEach(model.visibleReleases) { r in
                        Text(r.baseName).tag(r.id)
                    }
                }

                if let r = model.selectedRelease {
                    let runtime = model.runtimeTagInstalled(r.tag)
                    let toolName = LauncherInstaller.toolName(for: r)
                    InfoRow(label: "Nombre de la herramienta", value: toolName, tone: .good)
                    InfoRow(label: "Runtime", value: runtime?.path ?? "No compilado todavía",
                            tone: runtime == nil ? .warn : .good)

                    Divider()
                    Text("Launchers detectados").font(.headline)
                    ForEach(model.launchers) { launcher in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Image(systemName: launcher.present ? "checkmark.circle.fill" : "questionmark.circle")
                                    .foregroundStyle(launcher.present ? .green : .orange)
                                Text(launcher.label).bold()
                                Spacer()
                                if launcher.canInstall {
                                    Toggle("Instalar aquí", isOn: Binding(
                                        get: { model.selectedLauncherIDs.contains(launcher.id) },
                                        set: { on in
                                            if on { model.selectedLauncherIDs.append(launcher.id) }
                                            else { model.selectedLauncherIDs.removeAll { $0 == launcher.id } }
                                        }
                                    )).labelsHidden()
                                } else {
                                    Text("No detectado").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Text(launcher.detail).font(.caption).foregroundStyle(.secondary)
                            Text(launcher.toolsRoot).font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                    }

                    HStack {
                        Button("Instalar MacProton") {
                            model.installMacProton(release: r)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(runtime == nil || model.selectedLauncherIDs.isEmpty)
                        Button("Volver a detectar") { model.refreshLaunchers() }
                    }

                    Divider()
                    Text("Herramientas instaladas").font(.headline)
                    if model.installedTools.isEmpty {
                        Text("Ninguna todavía.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(model.installedTools) { tool in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(tool.name).bold()
                                    Text("\(tool.launcherID) · \(tool.path)")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Quitar", role: .destructive) { model.uninstallMacProton(tool) }
                            }
                        }
                    }
                } else {
                    Text("Cargando catálogo…").foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(24)
        }
    }
}

// MARK: - Juegos

struct GamesView: View {
    @EnvironmentObject var model: ManagerModel
    @State private var name = ""
    @State private var exePath = ""
    @State private var presetID = "generic"
    @State private var editingID: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Juegos y prefijos").font(.title2).bold()
                Text("Cada juego tiene su propio WINEPREFIX y lanzador con el ICD NVK (vía MoltenVK (Vulkan→Metal)). Los presets no abren ni ejecutan nada: solo rellenan argumentos/variables.")
                    .foregroundStyle(.secondary)

                GroupBox("Añadir juego") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            TextField("Nombre", text: $name).textFieldStyle(.roundedBorder)
                            Picker("Preset", selection: $presetID) {
                                ForEach(GamePreset.all) { p in Text(p.name).tag(p.id) }
                            }.frame(width: 260)
                        }
                        if let p = GamePreset.byID(presetID) {
                            Text(p.note).font(.caption).foregroundStyle(.secondary)
                        }
                        HStack {
                            TextField("Ruta al .exe / .bat", text: $exePath).textFieldStyle(.roundedBorder)
                            Button("Añadir") {
                                guard !exePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                                model.addGame(name: name, exePath: exePath, presetID: presetID)
                                name = ""; exePath = ""
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }.padding(6)
                }

                Divider()
                Text("Juegos configurados").font(.headline)
                if model.games.isEmpty {
                    Text("Ninguno. Añade un .exe o instala MacProton en Heroic/Steam.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(model.games) { g in
                    GameCard(gameID: g.id)
                        .environmentObject(model)
                }

                if model.runtimes.isEmpty {
                    Text("Aún no hay runtimes compilados. Ve a Versiones y compila uno.")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    Text("Runtimes: \(model.runtimes.map { $0.tag }.joined(separator: ", "))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(24)
        }
    }
}

struct GameCard: View {
    @EnvironmentObject var model: ManagerModel
    let gameID: String
    @State private var presetPick: String = "generic"

    private var game: GameProfile? { model.games.first { $0.id == gameID } }

    var body: some View {
        if let g = game {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(g.name).bold()
                    Tag(text: g.backend.rawValue)
                    if g.enableHidraw { Tag(text: "HIDRAW") }
                    if !g.preset.isEmpty { Tag(text: g.preset) }
                    Spacer()
                    Button("Borrar", role: .destructive) { model.removeGame(g) }
                }
                Text(g.exePath).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Text("Prefijo: \(g.prefixPath)").font(.caption2).foregroundStyle(.secondary)

                HStack {
                    Picker("Preset", selection: $presetPick) {
                        ForEach(GamePreset.all) { p in Text(p.name).tag(p.id) }
                    }.frame(width: 260)
                    Button("Aplicar preset") { model.applyPreset(presetPick, to: g.id) }
                }

                if let idx = model.games.firstIndex(where: { $0.id == g.id }) {
                    TextField("Argumentos", text: Binding(
                        get: { model.games[idx].arguments },
                        set: { model.games[idx].arguments = $0; model.save() }
                    )).textFieldStyle(.roundedBorder)
                    TextField("Variables extra (CLAVE=VAL ...)", text: Binding(
                        get: { model.games[idx].envExtra },
                        set: { model.games[idx].envExtra = $0; model.save() }
                    )).textFieldStyle(.roundedBorder)
                    HStack {
                        Toggle("Mando (HIDRAW)", isOn: Binding(
                            get: { model.games[idx].enableHidraw },
                            set: { model.games[idx].enableHidraw = $0; model.save() }
                        ))
                        Toggle("Log en prefijo", isOn: Binding(
                            get: { model.games[idx].logToPrefix },
                            set: { model.games[idx].logToPrefix = $0; model.save() }
                        ))
                        TextField("DXVK_HUD", text: Binding(
                            get: { model.games[idx].dxvkHud },
                            set: { model.games[idx].dxvkHud = $0; model.save() }
                        )).textFieldStyle(.roundedBorder).frame(width: 140)
                    }.font(.caption)
                }

                HStack {
                    Button("Preparar y lanzar") { model.prepareAndLaunch(g) }
                        .buttonStyle(.borderedProminent)
                    Button("Crear/actualizar lanzador") { model.showLauncher(g) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

// MARK: - Ajustes

struct SettingsView: View {
    @EnvironmentObject var model: ManagerModel

    var body: some View {
        Form {
            Section("Rutas") {
                LabelledField("Directorio de soporte", text: $model.settings.supportRoot)
                LabelledField("Fuentes", text: $model.settings.sourceRoot)
                LabelledField("Builds", text: $model.settings.buildRoot)
                LabelledField("Runtimes", text: $model.settings.runtimeRoot)
                LabelledField("config.plist de EFI (opcional)", text: $model.settings.efiConfigPath)
                LabelledField("Wine del sistema", text: $model.settings.wineSystemPath)
            }
            Section("Wine base") {
                LabelledField("URL del repo", text: $model.settings.wineSourceURL)
                Text("MacProt usa el commit de Wine fijado por el tag de GE-Proton seleccionado (gitlink). No usa una rama manual.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Stepper("Trabajos de compilación: \(model.settings.jobs)",
                        value: $model.settings.jobs, in: 1...16)
            }
            Section("Comportamiento") {
                Picker("Backend por defecto", selection: $model.settings.backend) {
                    ForEach(LaunchBackend.allCases) { b in Text(b.label).tag(b) }
                }
                Toggle("Comprobar parches al abrir", isOn: $model.settings.checkOnLaunch)
            }
            Section {
                Button("Guardar ajustes") { model.save() }
            }
        }
        .padding(20)
    }
}

struct LabelledField: View {
    let label: String
    @Binding var text: String
    init(_ label: String, text: Binding<String>) {
        self.label = label
        self._text = text
    }
    var body: some View {
        HStack {
            Text(label).frame(width: 200, alignment: .leading)
            TextField(label, text: $text).textFieldStyle(.roundedBorder)
        }
    }
}

// MARK: - Log

struct LogView: View {
    @EnvironmentObject var model: ManagerModel
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Log de compilación y lanzamiento").font(.title2).bold()
                Spacer()
                Button("Limpiar") { model.logLines.removeAll() }
            }
            ScrollView {
                Text(model.logLines.joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            if let n = model.notice {
                Text(n).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(24)
    }
}
