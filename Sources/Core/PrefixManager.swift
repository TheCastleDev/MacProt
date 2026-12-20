import Foundation

enum PrefixError: Error, LocalizedError {
    case unsupportedBackend(String)
    case missingWine(String)
    case missingExecutable(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedBackend(let b): return "Backend no operativo: \(b)"
        case .missingWine(let p): return "No se encontró Wine en \(p)"
        case .missingExecutable(let p): return "No se encontró el ejecutable \(p)"
        }
    }
}

enum PrefixManager {

    /// Crea (o reutiliza) el WINEPREFIX del juego ejecutando `wineboot -u`.
    static func createPrefix(for game: GameProfile, settings: AppSettings,
                             log: @escaping (String) -> Void) throws {
        try FileManager.default.createDirectory(atPath: game.prefixPath, withIntermediateDirectories: true)
        let wine = try wineBinary(for: game, settings: settings)
        log("Inicializando prefijo \(game.prefixPath)…")
        let r = shellRun(wine, args: ["wineboot", "-u"],
                         env: ["WINEPREFIX": game.prefixPath]) { log($0) }
        if !r.ok { log("Aviso: wineboot devolvió \(r.code). El prefijo puede estar incompleto.") }
    }

    static func wineBinary(for game: GameProfile, settings: AppSettings) throws -> String {
        switch game.backend {
        case .native:
            let root = settings.runtimeRoot + "/" + game.runtimeTag
            guard let w = Installer.wineBinary(in: root) else {
                throw PrefixError.missingWine(root)
            }
            return w
        case .systemWine:
            let candidates = [settings.wineSystemPath,
                              "/usr/local/bin/wine64", "/opt/homebrew/bin/wine64",
                              "/Applications/Wine Devel.app/Contents/Resources/wine/bin/wine64"]
            guard let w = candidates.first(where: { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }) else {
                throw PrefixError.missingWine("Wine del sistema")
            }
            return w
        case .forkNVK:
            let root = MachineProbe.forkRuntime
            let candidates = [root + "/bin/wine64", root + "/wine/bin/wine64"]
            guard let w = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                throw PrefixError.missingWine(root)
            }
            return w
        case .vm:
            throw PrefixError.unsupportedBackend("vm (requiere HVF sobre AMD-V; kern.hv_support=0)")
        }
    }

    /// Devuelve las variables de entorno para Vulkan (preferencia MoltenVK).
    static func environment(for game: GameProfile, settings: AppSettings? = nil) -> [String: String] {
        // Wine prefix y datos relocatables
        let wineRoot: String
        if let settings = settings, let w = try? wineBinary(for: game, settings: settings) {
            wineRoot = ((w as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        } else {
            wineRoot = ""
        }
        let runtimeICD = !wineRoot.isEmpty && FileManager.default.fileExists(atPath: wineRoot + "/Vulkan/MoltenVK_icd.json")
            ? wineRoot + "/Vulkan/MoltenVK_icd.json" : MachineProbe.defaultICD
        var env: [String: String] = [
            "WINEPREFIX": game.prefixPath,
            "VK_ICD_FILENAMES": runtimeICD,
            "VK_DRIVER_FILES": runtimeICD,
            "WINEDEBUG": game.logToPrefix ? "-all,+seh" : "-all",
            "PROTON_ENABLE_HIDRAW": game.enableHidraw ? "1" : "0",
            "DXVK_LOG_LEVEL": "none",
            "PROTON_LOG": "0",
        ]
        if !wineRoot.isEmpty {
            env["WINEDATADIR"] = wineRoot + "/share/wine"
            env["WINESERVER"] = wineRoot + "/bin/wineserver"
            env["DYLD_LIBRARY_PATH"] = wineRoot + "/lib/macprot-deps:" + wineRoot + "/Vulkan:" + wineRoot + "/Vulkan/Frameworks"
        }
        if !game.dxvkHud.trim().isEmpty { env["DXVK_HUD"] = game.dxvkHud.trim() }
        if game.esync { env["WINEESYNC"] = "1" }
        // Extras del usuario (sobrescriben).
        if !game.envExtra.trim().isEmpty {
            for part in game.envExtra.split(separator: " ") {
                let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                if kv.count == 2 { env[String(kv[0])] = String(kv[1]) }
            }
        }
        return env
    }

    /// Lanza el juego sin bloquear (devuelve el Process).
    @discardableResult
    static func launch(game: GameProfile, settings: AppSettings,
                       log: @escaping (String) -> Void) throws -> Process {
        guard FileManager.default.fileExists(atPath: game.exePath) else {
            throw PrefixError.missingExecutable(game.exePath)
        }
        let wine = try wineBinary(for: game, settings: settings)
        var args = [game.exePath]
        if !game.arguments.trim().isEmpty {
            args += game.arguments.split(separator: " ").map(String.init)
        }
        let env = environment(for: game, settings: settings)
        log("Lanzando \(game.name) con \(wine)")
        log("VK_ICD_FILENAMES=\(env["VK_ICD_FILENAMES"] ?? MachineProbe.defaultICD) (Vulkan (MoltenVK) → Metal)")
        if game.enableHidraw { log("PROTON_ENABLE_HIDRAW=1 (mandos habilitados)") }
        if !game.preset.isEmpty { log("Preset: \(game.preset)") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: wine)
        p.arguments = args
        p.environment = env.merging(ProcessInfo.processInfo.environment) { ours, _ in ours }
        do { try p.run() } catch { throw PrefixError.missingWine("\(error)") }
        return p
    }

    /// Escribe un `.command` de doble clic que fija el entorno y lanza el juego.
    @discardableResult
    static func writeLauncher(for game: GameProfile, settings: AppSettings) throws -> String {
        let wine = try wineBinary(for: game, settings: settings)
        let env = environment(for: game, settings: settings)
        let exports = env.sorted { $0.key < $1.key }.map { "export \($0.key)=\(shQuote($0.value))" }
            .joined(separator: "\n")
        let args = game.arguments.trim().isEmpty ? "" : " " + game.arguments
        let script = """
        #!/bin/bash
        # Lanzador generado por MacProt. Vía MoltenVK (Vulkan→Metal): Vulkan -> Vulkan (MoltenVK) -> Metal.
        # Preset: \(game.preset.isEmpty ? "ninguno" : game.preset)
        set -u
        \(exports)
        exec \(shQuote(wine)) \(shQuote(game.exePath))\(args)
        """
        let path = game.launchScriptPath
        try writeText(script, to: path)
        makeExecutable(path)
        return path
    }
}

private extension String {
    func trim() -> String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
