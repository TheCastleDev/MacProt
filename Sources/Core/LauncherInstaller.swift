import Foundation

/// Registra MacProton como herramienta de compatibilidad en los launchers detectados.
/// El nombre de la herramienta es `MacProton - <nombre de en que se basa>`, por ejemplo
/// `MacProton - GE-Proton11-14` o `MacProton - Proton 11.0-3`.
///
/// Sólo crea/escribe dentro de las carpetas de herramientas del launcher y del directorio
/// de soporte de MacProt. No toca EFI, NVRAM, SIP, kexts ni el driver NullMoth.
enum LauncherInstaller {

    static let namePrefix = "MacProton - "

    static func toolName(for release: ProtonRelease) -> String {
        namePrefix + release.baseName
    }

    /// Heroic en macOS no escanea `tools/proton`: sólo detecta bundles en `tools/wine`
    /// con `Contents/Info.plist`. Derivamos esa ruta desde la carpeta tools detectada.
    private static func heroicMacWineRoot(for launcher: DetectedLauncher) -> String? {
        guard launcher.kind == .heroic else { return nil }
        let suffix = "/tools/proton"
        guard launcher.toolsRoot.hasSuffix(suffix) else { return nil }
        return String(launcher.toolsRoot.dropLast(suffix.count)) + "/tools/wine"
    }

    /// Nombre que generaban las versiones anteriores (GitHub `name`, con " Released").
    private static func legacyToolName(for release: ProtonRelease) -> String {
        namePrefix + release.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Detección

    static func detect(settings: AppSettings = AppSettings()) -> [DetectedLauncher] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        var out: [DetectedLauncher] = []

        // Heroic: config.json → tools/proton (o compatibilitytools.d de Steam si así está configurado).
        let heroicApp = "/Applications/Heroic.app"
        let heroicData = "\(home)/Library/Application Support/heroic"
        let heroicTools = "\(home)/Library/Application Support/heroic/tools/proton"
        var heroicDetail = "Carpeta de tools/proton de Heroic. Si no existe, se crea."
        if let data = try? Data(contentsOf: URL(fileURLWithPath: "\(heroicData)/config.json")),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let toSteam = (json["downloadProtonToSteam"] as? Bool) ?? false
            let steamPath = json["defaultSteamPath"] as? String ?? ""
            if toSteam && !steamPath.isEmpty {
                heroicDetail += " Heroic tiene activado «downloadProtonToSteam» hacia \(steamPath): también se instala en Steam/compatibilitytools.d."
            }
        }
        out.append(DetectedLauncher(id: "heroic", kind: .heroic, label: LauncherKind.heroic.label,
                                    appPath: heroicApp, dataPath: heroicData, toolsRoot: heroicTools,
                                    detail: heroicDetail,
                                    present: fm.fileExists(atPath: heroicApp) || fm.fileExists(atPath: heroicData)))

        // Steam: compatibilitytools.d (Steam Play en macOS está inerte; se registra igualmente).
        let steamApp = "/Applications/Steam.app"
        let steamData = "\(home)/Library/Application Support/Steam"
        let steamTools = "\(home)/Library/Application Support/Steam/compatibilitytools.d"
        out.append(DetectedLauncher(id: "steam", kind: .steam, label: LauncherKind.steam.label,
                                    appPath: steamApp, dataPath: steamData, toolsRoot: steamTools,
                                    detail: "Steam/compatibilitytools.d. En macOS Steam Play está inerte salvo con NotProton/CrossOver; se crea si falta.",
                                    present: fm.fileExists(atPath: steamApp) || fm.fileExists(atPath: steamData)))

        // NotProton: runners/ guarda las copias parcheadas de CrossOver.
        let npApp = "/Applications/NotProton.app"
        let npData = "\(home)/Library/Application Support/notproton"
        let npTools = "\(home)/Library/Application Support/notproton/runners"
        let npPresent = fm.fileExists(atPath: npApp) || fm.fileExists(atPath: npData) || fm.fileExists(atPath: npTools)
        out.append(DetectedLauncher(id: "notproton", kind: .notproton, label: LauncherKind.notproton.label,
                                    appPath: npApp, dataPath: npData, toolsRoot: npTools,
                                    detail: "NotProton usa runners/; es Apple Silicon (arm64) y exige CrossOver de pago. Sólo se escribe aquí si está instalado.",
                                    present: npPresent))
        return out
    }

    // MARK: - Herramientas instaladas

    static func installedTools(in launchers: [DetectedLauncher]) -> [InstalledMacProtonTool] {
        let fm = FileManager.default
        var out: [InstalledMacProtonTool] = []
        for launcher in launchers {
            var roots = [launcher.toolsRoot]
            if let wineRoot = heroicMacWineRoot(for: launcher) { roots.append(wineRoot) }
            for root in roots where fm.fileExists(atPath: root) {
                guard let names = try? fm.contentsOfDirectory(atPath: root) else { continue }
                for name in names where name.hasPrefix(namePrefix) {
                    let dir = root + "/" + name
                    guard fm.fileExists(atPath: dir + "/proton") ||
                          fm.fileExists(atPath: dir + "/Contents/Info.plist") else { continue }
                    var base = String(name.dropFirst(namePrefix.count))
                    var runtime = ""
                    var installed = Date()
                    if let data = try? Data(contentsOf: URL(fileURLWithPath: dir + "/MacProtTool.json")),
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        base = json["baseName"] as? String ?? base
                        runtime = json["runtimePath"] as? String ?? ""
                        if let s = json["installedAt"] as? String { installed = isoDate(s) ?? Date() }
                    }
                    out.append(InstalledMacProtonTool(launcherID: launcher.id, name: name, baseName: base,
                                                      path: dir, runtimePath: runtime, installedAt: installed))
                }
            }
        }
        return out.sorted { $0.installedAt > $1.installedAt }
    }

    // MARK: - Instalación

    @discardableResult
    static func install(release: ProtonRelease,
                        runtime: InstalledRuntime,
                        launchers: [DetectedLauncher],
                        icd: String = MachineProbe.defaultICD,
                        log: ((String) -> Void)? = nil) throws -> [LauncherInstallResult] {
        guard let wine = Installer.wineBinary(in: runtime.path) else {
            throw LauncherError.missingWine(runtime.path)
        }
        let wineDir = (wine as NSString).deletingLastPathComponent
        let server = wineDir + "/wineserver"
        let hasServer = FileManager.default.isExecutableFile(atPath: server)
        let tool = toolName(for: release)

        var results: [LauncherInstallResult] = []
        for launcher in launchers {
            do {
                guard launcher.canInstall else {
                    results.append(LauncherInstallResult(launcherID: launcher.id,
                                                         launcherLabel: launcher.label,
                                                         toolPath: "", ok: false,
                                                         message: "Launcher no detectado; no se crea la carpeta."))
                    continue
                }
                if !FileManager.default.fileExists(atPath: launcher.toolsRoot) {
                    try FileManager.default.createDirectory(atPath: launcher.toolsRoot,
                                                            withIntermediateDirectories: true)
                    log?("Creada carpeta \(launcher.toolsRoot)")
                }
                // Limpieza del nombre antiguo con " Released" (GitHub name, no tag).
                let legacy = legacyToolName(for: release)
                if legacy != tool {
                    let old = launcher.toolsRoot + "/" + legacy
                    if FileManager.default.fileExists(atPath: old) {
                        try? FileManager.default.removeItem(atPath: old)
                        log?("Eliminada herramienta con nombre antiguo: \(old)")
                    }
                }
                let dir = launcher.toolsRoot + "/" + tool
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

                let main = protonScript(tool: tool, wine: wine, icd: icd, prefix: dir + "/pfx",
                                        stripVerbs: true)
                let protonPath = dir + "/proton"
                try writeText(main, to: protonPath)
                makeExecutable(protonPath)

                // Heroic busca <tool>/files/bin/wine (o dist/bin/wine) para derivar el Wine bins.
                let filesBin = dir + "/files/bin"
                try FileManager.default.createDirectory(atPath: filesBin, withIntermediateDirectories: true)
                let winePath = filesBin + "/wine"
                try writeText(protonScript(tool: tool, wine: wine, icd: icd, prefix: dir + "/pfx",
                                           stripVerbs: false), to: winePath)
                makeExecutable(winePath)
                if hasServer {
                    let serverPath = filesBin + "/wineserver"
                    try writeText("#!/bin/bash\nexec \(shQuote(server)) \"$@\"\n", to: serverPath)
                    makeExecutable(serverPath)
                }

                // Steam / Heroic compatibility tools (informativo en macOS).
                try writeText(vdf(tool: tool, toOS: "macos"), to: dir + "/toolmanifest.vdf")
                try writeText(vdf(tool: tool, toOS: "macos"), to: dir + "/compatibilitytool.vdf")

                let meta: [String: Any] = [
                    "name": tool,
                    "baseName": release.baseName,
                    "releaseTag": release.tag,
                    "family": release.family.rawValue,
                    "runtimePath": runtime.path,
                    "wine": wine,
                    "icd": icd,
                    "launcherID": launcher.id,
                    "installedAt": ISO8601DateFormatter().string(from: Date())
                ]
                if let data = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted]) {
                    try data.write(to: URL(fileURLWithPath: dir + "/MacProtTool.json"), options: .atomic)
                }

                // Heroic en macOS sólo lista bundles de tools/wine con Info.plist.
                // El nombre visible se compone como CFBundleName + " - " + CFBundleShortVersionString.
                if let wineRoot = heroicMacWineRoot(for: launcher) {
                    if !FileManager.default.fileExists(atPath: wineRoot) {
                        try FileManager.default.createDirectory(atPath: wineRoot, withIntermediateDirectories: true)
                    }
                    let oldWine = wineRoot + "/" + legacy
                    if legacy != tool, FileManager.default.fileExists(atPath: oldWine) {
                        try? FileManager.default.removeItem(atPath: oldWine)
                    }
                    try installHeroicMacBundle(tool: tool, base: release.baseName, wine: wine,
                                               server: hasServer ? server : nil, icd: icd,
                                               prefix: dir + "/pfx", root: wineRoot)
                    log?("Heroic (macOS): bundle \(tool) registrado en \(wineRoot)")
                    let repaired = try HeroicGameConfig.repairMissingEnvironmentOptions()
                    if repaired > 0 { log?("Heroic: \(repaired) configuraciones MacProton reparadas con backup") }
                }

                let message = "Instalado \(tool) en \(dir)"
                log?(message)
                results.append(LauncherInstallResult(launcherID: launcher.id,
                                                     launcherLabel: launcher.label,
                                                     toolPath: dir, ok: true, message: message))
            } catch {
                let message = "\(launcher.label): \(error.localizedDescription)"
                log?("ERROR: \(message)")
                results.append(LauncherInstallResult(launcherID: launcher.id,
                                                     launcherLabel: launcher.label,
                                                     toolPath: "", ok: false, message: message))
            }
        }
        return results
    }

    static func uninstall(tool: InstalledMacProtonTool) throws {
        guard tool.name.hasPrefix(namePrefix) else {
            throw LauncherError.notMacProton(tool.path)
        }
        try FileManager.default.removeItem(atPath: tool.path)
        // En macOS Heroic la herramienta tiene un bundle hermano en tools/wine.
        // Se elimina en ambos sentidos: el listado muestra las dos rutas.
        let siblings = [
            tool.path.replacingOccurrences(of: "/tools/proton/", with: "/tools/wine/"),
            tool.path.replacingOccurrences(of: "/tools/wine/", with: "/tools/proton/")
        ]
        for sibling in siblings where sibling != tool.path &&
            FileManager.default.fileExists(atPath: sibling) {
            try? FileManager.default.removeItem(atPath: sibling)
        }
    }

    /// Crea el bundle que Heroic detecta en macOS bajo `tools/wine`.
    private static func installHeroicMacBundle(tool: String, base: String, wine: String,
                                               server: String?, icd: String, prefix: String,
                                               root: String) throws {
        let fm = FileManager.default
        let bundle = root + "/" + tool
        let resources = bundle + "/Contents/Resources/wine"
        let bin = resources + "/bin"
        try fm.createDirectory(atPath: bin, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundleName": "MacProton",
            "CFBundleShortVersionString": base,
            "CFBundleIdentifier": "com.macprot.wine",
            "CFBundlePackageType": "APPL"
        ]
        (plist as NSDictionary).write(toFile: bundle + "/Contents/Info.plist", atomically: true)

        // Heroic prefiere wine64; ambos son wrappers que fijan el ICD NVK.
        for name in ["wine64", "wine"] {
            let path = bin + "/" + name
            try writeText(protonScript(tool: tool, wine: wine, icd: icd, prefix: prefix,
                                       stripVerbs: false), to: path)
            makeExecutable(path)
        }
        if let server {
            let path = bin + "/wineserver"
            try writeText("#!/bin/bash\nexec \(shQuote(server)) \"$@\"\n", to: path)
            makeExecutable(path)
        }
        let lib = (wine as NSString).deletingLastPathComponent + "/../lib"
        let libLink = resources + "/lib"
        if !fm.fileExists(atPath: libLink) {
            try? fm.createSymbolicLink(atPath: libLink, withDestinationPath: lib)
        }
        guard fm.fileExists(atPath: libLink) else {
            throw LauncherError.missingWine(root)
        }
    }

    // MARK: - Plantillas

    private static func protonScript(tool: String, wine: String, icd: String,
                                     prefix: String, stripVerbs: Bool) -> String {
        let verb = stripVerbs ? """
        case "${1:-}" in
          run|waitforexitandrun|runinprefix|proton) shift ;;
        esac
        """ : ""
        return """
        #!/bin/bash
        # \(tool): Wine Mach-O x86_64 con parches GE + ICD Vulkan (preferencia MoltenVK).
        # Vulkan (MoltenVK) -> Metal. Se usa MoltenVK como ICD Vulkan (si está disponible). Generado por MacProt.
        # Relocatable: funciona aunque el runtime se mueva (DMG/otra máquina).
        set -u
        SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
        TOOL_ROOT="$(cd "$SELF_DIR/.." 2>/dev/null && pwd || true)"
        WINE=\(shQuote(wine))
        # Si la ruta absoluta no existe (runtime reubicado), resolver relativo al propio script.
        if [ ! -x "$WINE" ]; then
          for cand in \
            "$SELF_DIR/wine64" "$SELF_DIR/wine" \
            "$TOOL_ROOT/bin/wine64" "$TOOL_ROOT/bin/wine" \
            "$TOOL_ROOT/../bin/wine64" "$TOOL_ROOT/../bin/wine"; do
            if [ -x "$cand" ]; then WINE="$cand"; break; fi
          done
        fi
        WINE_ROOT="$(cd "$(dirname "$WINE")/.." && pwd)"
        export VK_ICD_FILENAMES="${VK_ICD_FILENAMES:-$WINE_ROOT/Vulkan/MoltenVK_icd.json}"
        export VK_DRIVER_FILES="${VK_DRIVER_FILES:-$VK_ICD_FILENAMES}"
        export DYLD_LIBRARY_PATH="$WINE_ROOT/lib/macprot-deps:$WINE_ROOT/Vulkan:$WINE_ROOT/Vulkan/Frameworks${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
        unset DYLD_INSERT_LIBRARIES
        if [ -z "${WINEPREFIX:-}" ]; then WINEPREFIX=\(shQuote(prefix)); fi
        export WINEPREFIX
        export WINEDEBUG="${WINEDEBUG:--all}"
        export WINEDATADIR="${WINEDATADIR:-$WINE_ROOT/share/wine}"
        export WINESERVER="${WINESERVER:-$WINE_ROOT/bin/wineserver}"
        # macOS: winebus marca todo gamepad del bus IOHID como hidraw y lo
        # descarta salvo que PROTON_ENABLE_HIDRAW lo autorice. Sin esto el mando
        # no llega a XInput (el juego no lo ve).
        export PROTON_ENABLE_HIDRAW="${PROTON_ENABLE_HIDRAW:-1}"
        export DXVK_LOG_LEVEL="${DXVK_LOG_LEVEL:-none}"
        export PROTON_LOG="${PROTON_LOG:-0}"
        # Sin Homebrew: solo runtime/locales.
        export PATH="$WINE_ROOT/bin:$PATH"
        \(verb)
        exec "$WINE" "$@"
        """
    }

    private static func vdf(tool: String, toOS: String) -> String {
        let escaped = tool.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return """
        "compatibilitytools"
        {
          "compat_tools"
          {
            "\(escaped)"
            {
              "install_path" "."
              "display_name" "\(escaped)"
              "from_oslist" "windows"
              "to_oslist" "\(toOS)"
            }
          }
        }
        """
    }
}
