import Foundation

@main
struct MacProtCLI {
    static func main() {
        do { try run() }
        catch {
            print("ERROR: \(error.localizedDescription)")
            exit(1)
        }
    }

    private static func run() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        let cmd = args.first ?? "help"
        let settings = AppSettings()

        switch cmd {
        case "probe":
            let m = MachineProbe.probe(settings: settings,
                                       externalConfigPath: settings.efiConfigPath)
            print("Equipo:        \(m.modelIdentifier) / \(m.architecture)")
            print("CPU:           \(m.cpuModel)")
            print("macOS:         \(m.macOSVersion)")
            print("GPU:           \(m.gpuName) [\(m.gpuVendorID):\(m.gpuDeviceID)]")
            print("Metal:         \(m.metalSupport)")
            print("NullMoth:      \(m.nullMothVersion) \(m.nullMothKexts.joined(separator: ", "))")
            print("boot-args:     \(m.bootArgs)")
            print("ICD NVK:       \(m.nvkFound ? m.nvkICDPath : "NO") (API \(m.nvkAPIVersion))")
            print("Plugin NVMTL:  \(m.metalPluginFound ? "sí" : "no")")
            print("EFI config:    \(m.efiConfigPath ?? "no leída")")
            print("EFI boot-args: \(m.efiBootArgs ?? "—")")

        case "catalog":
            let (releases, warn) = VersionCatalog.shared.load()
            for r in releases {
                print("\(r.family.label)  \(r.tag)  \(r.sizeLabel)  \(r.tarballURL ?? "sin asset")")
            }
            if let warn { print("AVISO: \(warn)") }

        case "check":
            guard let tag = args.dropFirst().first else {
                print("Uso: macprot check <tag>   (ej. GE-Proton11-14)"); return
            }
            let m = MachineProbe.probe(settings: settings)
            let (releases, _) = VersionCatalog.shared.load()
            let release = releases.first { $0.tag == tag } ?? ProtonRelease(
                tag: tag, family: .ge, title: tag, publishedAt: nil,
                tarballURL: nil, checksumURL: nil, sizeBytes: nil)
            print("=== \(release.tag) ===")
            let checks = PatchEngine.checkAll(release: release, machine: m, force: true)
            for g in PatchRules.all {
                let c = checks[g.id]!
                print("  \(g.id.rawValue): \(c.state.rawValue) — \(c.detail)")
            }

        case "build":
            guard let tag = args.dropFirst().first else {
                print("Uso: macprot build <tag>"); return
            }
            let (releases, _) = VersionCatalog.shared.load()
            guard let r = releases.first(where: { $0.tag == tag }) else {
                print("No se encontró \(tag) en el catálogo"); return
            }
            let groups = PatchRules.all.filter { settings.selectedGroups.contains($0.id) }
            let installed = try BuildPipeline.build(release: r, settings: settings, groups: groups,
                                                    log: { print($0) })
            print("Runtime instalado: \(installed.path)")

        case "launchers":
            let ls = LauncherInstaller.detect(settings: settings)
            for l in ls {
                print("\(l.label): \(l.present ? "detectado" : "no detectado") | tools=\(l.toolsRoot) \(l.toolsRootExists ? "(existe)" : "(se creará si aplica)")")
                print("  \(l.detail)")
            }
            let tools = LauncherInstaller.installedTools(in: ls)
            if tools.isEmpty {
                print("MacProton instalado: ninguno")
            } else {
                for t in tools { print("MacProton instalado: \(t.name) [\(t.launcherID)] → \(t.path)") }
            }

        case "install", "install-tool":
            guard let tag = args.dropFirst().first else {
                print("Uso: macprot install <tag>   (ej. GE-Proton11-14)"); return
            }
            let (releases, _) = VersionCatalog.shared.load()
            let release = releases.first { $0.tag == tag } ?? ProtonRelease(
                tag: tag, family: .ge, title: tag, publishedAt: nil,
                tarballURL: nil, checksumURL: nil, sizeBytes: nil)
            guard let runtime = Installer.listRuntimes(root: settings.runtimeRoot)
                    .first(where: { $0.tag == tag }) else {
                print("No hay runtime compilado para \(tag). Ejecuta primero: macprot build \(tag)")
                return
            }
            let targets = LauncherInstaller.detect(settings: settings).filter { $0.canInstall }
            let results = try LauncherInstaller.install(release: release, runtime: runtime,
                                                       launchers: targets, log: { print($0) })
            print("Herramienta: \(LauncherInstaller.toolName(for: release))")
            for r in results { print("\(r.ok ? "OK " : "ERR") \(r.launcherLabel): \(r.message)") }

        case "uninstall-tool":
            guard let query = args.dropFirst().first else {
                print("Uso: macprot uninstall-tool <nombre o tag>"); return
            }
            let ls = LauncherInstaller.detect(settings: settings)
            let tools = LauncherInstaller.installedTools(in: ls).filter {
                $0.name == query || $0.baseName == query || $0.name.contains(query)
            }
            guard !tools.isEmpty else { print("No se encontró ninguna herramienta MacProton para «\(query)»"); return }
            for tool in tools {
                try LauncherInstaller.uninstall(tool: tool)
                print("Quitado \(tool.name) de \(tool.launcherID)")
            }

        case "games":
            let path = settings.supportRoot + "/state.json"
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let s = try? JSONDecoder().decode(PersistedState.self, from: data) else {
                print("No hay estado guardado todavía."); return
            }
            for g in s.games { print("\(g.name): \(g.exePath) [\(g.backend.rawValue)] → \(g.prefixPath)") }
            for r in Installer.listRuntimes(root: settings.runtimeRoot) {
                print("runtime \(r.tag): \(r.path)")
            }

        case "launch":
            guard let name = args.dropFirst().first else {
                print("Uso: macprot launch <nombre>"); return
            }
            let path = settings.supportRoot + "/state.json"
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let s = try? JSONDecoder().decode(PersistedState.self, from: data),
                  let g = s.games.first(where: { $0.name == name }) else {
                print("No se encontró el juego \(name)"); return
            }
            try PrefixManager.createPrefix(for: g, settings: settings, log: { print($0) })
            try PrefixManager.writeLauncher(for: g, settings: settings)
            try PrefixManager.launch(game: g, settings: settings, log: { print($0) })

        default:
            print("""
            MacProt CLI
              probe              Muestra GPU, NullMoth, boot-args e ICD NVK
              catalog            Lista versiones de GE-Proton y Proton
              check <tag>        Comprueba los grupos de parches de un tag
              build <tag>        Clona, parchea y compila un runtime Wine + NVK
              launchers          Detecta Heroic / Steam / NotProton y sus carpetas
              install <tag>      Instala «MacProton - <base>» en los launchers detectados
              uninstall-tool <q> Quita una herramienta MacProton instalada
              games              Lista juegos y runtimes instalados
              launch <nombre>    Prepara el prefijo y lanza un juego

            Nota: MacProt nunca modifica EFI, NVRAM, SIP ni el driver NullMoth.
            """)
        }
    }
}
