import Foundation

enum MillenniumPluginInstaller {
    private static let pluginName = "macprot_compat"
    private static var pluginRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Millennium/plugins", isDirectory: true)
    }
    private static var destination: URL { pluginRoot.appendingPathComponent(pluginName, isDirectory: true) }
    private static var backup: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacProt/Backups/MillenniumPlugin/macprot_compat", isDirectory: true)
    }
    private static var bundledSource: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Millennium-Plugin/\(pluginName)", isDirectory: true)
    }

    static func isInstalled() -> Bool {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: destination.appendingPathComponent("plugin.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["version"] as? String) == "0.3.0",
              SteamWindowsInstallConfig.nativeCompatibilityPageEnabled,
              SteamWindowsInstallConfig.isEnabled else { return false }
        return fm.fileExists(atPath: destination.appendingPathComponent(".millennium/Dist/index.js").path)
            && fm.fileExists(atPath: destination.appendingPathComponent("backend/main.lua").path)
            && fm.fileExists(atPath: destination.appendingPathComponent("millennium.toml").path)
    }

    static func install() throws {
        let fm = FileManager.default
        guard let source = bundledSource,
              fm.fileExists(atPath: source.appendingPathComponent("plugin.json").path),
              fm.fileExists(atPath: source.appendingPathComponent(".millennium/Dist/index.js").path),
              fm.fileExists(atPath: source.appendingPathComponent("backend/main.lua").path) else {
            throw InstallerError.pluginPayloadMissing
        }
        try fm.createDirectory(at: pluginRoot, withIntermediateDirectories: true)
        if fm.fileExists(atPath: destination.path), !fm.fileExists(atPath: backup.path) {
            try fm.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: destination, to: backup)
        }
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        do {
            try fm.copyItem(at: source, to: destination)
            try SteamWindowsInstallConfig.enable()
        } catch {
            if fm.fileExists(atPath: destination.path) { try? fm.removeItem(at: destination) }
            if fm.fileExists(atPath: backup.path) {
                try? fm.copyItem(at: backup, to: destination)
            }
            throw error
        }
    }

    @discardableResult
    static func remove() throws -> Bool {
        let fm = FileManager.default
        let nativeUIRestored = try SteamWindowsInstallConfig.disable()
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        if fm.fileExists(atPath: backup.path) {
            try fm.createDirectory(at: pluginRoot, withIntermediateDirectories: true)
            try fm.copyItem(at: backup, to: destination)
            try fm.removeItem(at: backup)
        }
        return nativeUIRestored
    }
}

private enum InstallerError: LocalizedError {
    case pluginPayloadMissing
    var errorDescription: String? {
        switch self {
        case .pluginPayloadMissing:
            return "No encuentro el plugin incluido en MacProt.app. Recompila la app para restaurar sus recursos."
        }
    }
}
