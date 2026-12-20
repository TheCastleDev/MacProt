import Foundation
import Combine
import AppKit

final class ManagerModel: ObservableObject {

    @Published var settings = AppSettings()
    @Published var machine = MachineProfile()
    @Published var releases: [ProtonRelease] = []
    @Published var versionStates: [String: VersionState] = [:]
    @Published var games: [GameProfile] = []
    @Published var runtimes: [InstalledRuntime] = []
    @Published var launchers: [DetectedLauncher] = []
    @Published var installedTools: [InstalledMacProtonTool] = []
    @Published var millenniumPluginInstalled = false
    @Published var selectedLauncherIDs: [String] = []
    @Published var selectedReleaseID: String?
    @Published var logLines: [String] = []
    @Published var progress = JobProgress()
    @Published var busy = false
    @Published var warning: String?
    @Published var notice: String?

    private var statePath: String { settings.supportRoot + "/state.json" }

    var selectedRelease: ProtonRelease? {
        releases.first { $0.id == selectedReleaseID }
    }

    var visibleReleases: [ProtonRelease] {
        settings.showOnlyGE ? releases.filter { $0.family == .ge } : releases
    }

    var selectedVersionState: VersionState? {
        guard let id = selectedReleaseID else { return nil }
        return versionStates[id]
    }

    // MARK: - Carga

    func load() {
        loadState()
        machine = MachineProbe.probe(settings: settings,
                                     externalConfigPath: settings.efiConfigPath)
        let (found, warn) = VersionCatalog.shared.load()
        releases = found
        warning = warn
        if selectedReleaseID == nil { selectedReleaseID = releases.first?.id }
        refreshRuntimes()
        refreshLaunchers()
        refreshMillenniumPluginState()
        if settings.checkOnLaunch, let r = selectedRelease { check(release: r) }
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: statePath)),
              let s = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        settings = s.settings
        versionStates = s.versions
        games = s.games
        runtimes = s.runtimes
        if let m = s.machine { machine = m }
    }

    func save() {
        var s = PersistedState()
        s.settings = settings
        s.versions = versionStates
        s.games = games
        s.runtimes = runtimes
        s.machine = machine
        if let data = try? JSONEncoder().encode(s) {
            try? data.write(to: URL(fileURLWithPath: statePath), options: .atomic)
        }
    }

    private func refreshRuntimes() {
        runtimes = Installer.listRuntimes(root: settings.runtimeRoot)
    }

    func refreshLaunchers() {
        launchers = LauncherInstaller.detect(settings: settings)
        installedTools = LauncherInstaller.installedTools(in: launchers)
        if selectedLauncherIDs.isEmpty {
            selectedLauncherIDs = launchers.filter { $0.canInstall }.map { $0.id }
        }
    }

    // MARK: - Registro

    func appendLog(_ line: String) {
        DispatchQueue.main.async {
            self.logLines.append(line)
            if self.logLines.count > 600 { self.logLines.removeFirst(self.logLines.count - 600) }
        }
    }

    // MARK: - Comprobación de parches

    func check(release: ProtonRelease, force: Bool = false) {
        var state = versionStates[release.id] ?? VersionState(release: release)
        state.release = release
        for g in PatchRules.all {
            var c = state.checks[g.id] ?? GroupCheck(groupID: g.id, state: .checking,
                                                     detail: "", checkedAt: nil)
            c.state = .checking
            state.checks[g.id] = c
        }
        versionStates[release.id] = state

        DispatchQueue.global(qos: .userInitiated).async {
            let checks = PatchEngine.checkAll(release: release, machine: self.machine, force: force)
            DispatchQueue.main.async {
                var s = self.versionStates[release.id] ?? VersionState(release: release)
                s.checks = checks
                s.release = release
                self.versionStates[release.id] = s
                self.save()
            }
        }
    }

    // MARK: - Compilación

    func build(release: ProtonRelease) {
        guard !busy else { return }
        busy = true
        progress = JobProgress(title: "Compilando \(release.tag)", detail: "", fraction: 0, isRunning: true)
        let selected = PatchRules.all.filter { settings.selectedGroups.contains($0.id) }
        let cfg = settings
        let mach = machine
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let r = try BuildPipeline.build(release: release, settings: cfg, groups: selected,
                                                log: { [weak self] in self?.appendLog($0) },
                                                progress: { f, text in
                                                    DispatchQueue.main.async {
                                                        self.progress.fraction = f
                                                        self.progress.detail = text
                                                    }
                                                })
                DispatchQueue.main.async {
                    var vs = self.versionStates[release.id] ?? VersionState(release: release)
                    vs.runtimePath = r.path
                    vs.lastBuiltAt = r.installedAt
                    self.versionStates[release.id] = vs
                    self.versionStates[release.id]?.checks = PatchEngine.checkAll(release: release, machine: mach)
                    self.refreshRuntimes()
                    self.progress.finishedOK = true
                    self.progress.isRunning = false
                    self.busy = false
                    self.notice = "Runtime instalado en \(r.path)"
                    self.save()
                }
            } catch {
                DispatchQueue.main.async {
                    self.appendLog("ERROR: \(error.localizedDescription)")
                    self.progress.finishedOK = false
                    self.progress.isRunning = false
                    self.busy = false
                    self.notice = error.localizedDescription
                }
            }
        }
    }

    // MARK: - MacProton en launchers

    func repairHeroicConfigurations() {
        do {
            let count = try HeroicGameConfig.repairMissingEnvironmentOptions()
            notice = "Heroic: \(count) configuraciones reparadas. Los backups están en MacProt/Backups/Heroic."
        } catch {
            notice = error.localizedDescription
        }
    }

    func refreshMillenniumPluginState() {
        millenniumPluginInstalled = MillenniumPluginInstaller.isInstalled()
    }

    func installMillenniumPlugin() {
        do {
            try MillenniumPluginInstaller.install()
            refreshMillenniumPluginState()
            notice = "Integración nativa instalada con backup. Reinicia Steam para mostrar Compatibilidad en Propiedades y el botón Instalar de los juegos Windows."
        } catch {
            notice = error.localizedDescription
            appendLog("ERROR plugin Millennium: \(error.localizedDescription)")
        }
    }

    func removeMillenniumPlugin() {
        do {
            let nativeUIRestored = try MillenniumPluginInstaller.remove()
            refreshMillenniumPluginState()
            notice = nativeUIRestored
                ? "Integración retirada: se restauró sp.js y el plugin previo; se desactivó la opción Windows añadida por MacProt. Reinicia Steam."
                : "Integración retirada y configuración Windows restaurada. Steam cambió sp.js desde el último parche, así que conservé el archivo actual y el backup en ~/Library/Application Support/MacProt/Backups/Steam."
        } catch {
            notice = error.localizedDescription
            appendLog("ERROR plugin Millennium: \(error.localizedDescription)")
        }
    }

    var toolNameForSelection: String? {
        guard let r = selectedRelease else { return nil }
        return LauncherInstaller.toolName(for: r)
    }

    func runtimeTagInstalled(_ tag: String) -> InstalledRuntime? {
        runtimes.first { $0.tag == tag }
    }

    func installMacProton(release: ProtonRelease) {
        guard let runtime = runtimeTagInstalled(release.tag) else {
            notice = "Primero compila \(release.tag); luego se puede instalar MacProton en los launchers."
            return
        }
        let targets = launchers.filter { selectedLauncherIDs.contains($0.id) && $0.canInstall }
        guard !targets.isEmpty else {
            notice = "No hay launchers seleccionados. Detecta o marca Heroic/Steam/NotProton."
            return
        }
        do {
            let results = try LauncherInstaller.install(release: release, runtime: runtime,
                                                       launchers: targets,
                                                       icd: machine.nvkICDPath) { self.appendLog($0) }
            refreshLaunchers()
            let ok = results.filter { $0.ok }.count
            notice = "MacProton instalado en \(ok)/\(results.count) launchers: \(LauncherInstaller.toolName(for: release))"
        } catch {
            appendLog("ERROR: \(error.localizedDescription)")
            notice = error.localizedDescription
        }
    }

    func uninstallMacProton(_ tool: InstalledMacProtonTool) {
        do {
            try LauncherInstaller.uninstall(tool: tool)
            refreshLaunchers()
            notice = "Quitado \(tool.name) de \(tool.launcherID)"
        } catch {
            notice = error.localizedDescription
        }
    }

    // MARK: - Juegos

    func addGame(name: String, exePath: String, presetID: String = "generic") {
        let clean = name.trim().isEmpty ? (exePath as NSString).lastPathComponent : name.trim()
        let slug = clean.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        let preset = GamePreset.byID(presetID) ?? GamePreset.all.first!
        let g = GameProfile(name: clean,
                            exePath: exePath,
                            prefixPath: settings.supportRoot + "/Prefixes/\(slug)",
                            runtimeTag: selectedRelease?.tag ?? runtimes.first?.tag ?? "",
                            backend: settings.backend,
                            arguments: preset.arguments,
                            envExtra: preset.envExtra,
                            preset: preset.name,
                            enableHidraw: preset.enableHidraw,
                            dxvkHud: preset.dxvkHud)
        games.append(g)
        save()
    }

    func applyPreset(_ presetID: String, to gameID: String) {
        guard let preset = GamePreset.byID(presetID),
              let idx = games.firstIndex(where: { $0.id == gameID }) else { return }
        games[idx].arguments = preset.arguments
        games[idx].envExtra = preset.envExtra
        games[idx].preset = preset.name
        games[idx].enableHidraw = preset.enableHidraw
        games[idx].dxvkHud = preset.dxvkHud
        save()
    }

    func removeGame(_ game: GameProfile) {
        games.removeAll { $0.id == game.id }
        save()
    }

    func prepareAndLaunch(_ game: GameProfile) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try PrefixManager.createPrefix(for: game, settings: self.settings) { self.appendLog($0) }
                try PrefixManager.writeLauncher(for: game, settings: self.settings)
                try PrefixManager.launch(game: game, settings: self.settings) { self.appendLog($0) }
                DispatchQueue.main.async { self.notice = "Lanzado \(game.name)" }
            } catch {
                DispatchQueue.main.async {
                    self.appendLog("ERROR: \(error.localizedDescription)")
                    self.notice = error.localizedDescription
                }
            }
        }
    }

    func showLauncher(_ game: GameProfile) {
        do {
            let p = try PrefixManager.writeLauncher(for: game, settings: settings)
            notice = "Lanzador: \(p)"
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 80),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            let label = NSTextField(string: p)
            label.isBezeled = false
            label.drawsBackground = false
            label.isEditable = false
            label.frame = NSRect(x: 16, y: 30, width: 470, height: 20)
            panel.contentView?.addSubview(label)
            panel.title = "MacProt"
            panel.makeKeyAndOrderFront(nil)
        } catch {
            notice = error.localizedDescription
        }
    }
}

private extension String {
    func trim() -> String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
