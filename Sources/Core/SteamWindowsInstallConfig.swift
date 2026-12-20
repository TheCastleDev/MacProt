import Foundation

enum SteamWindowsInstallConfig {
    private static let setting = "@sSteamCmdForcePlatformType windows"
    private static var steamDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS", isDirectory: true)
    }
    private static var configURL: URL { steamDirectory.appendingPathComponent("steam_dev.cfg") }
    private static var steamUIURL: URL { steamDirectory.appendingPathComponent("steamui/sp.js") }
    private static var backupRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacProt/Backups/Steam", isDirectory: true)
    }
    private static var backupURL: URL { backupRoot.appendingPathComponent("steam_dev.cfg.original") }
    private static var addedMarker: URL { backupRoot.appendingPathComponent("steam_dev.cfg.macprot-line-added") }
    private static var createdMarker: URL { backupRoot.appendingPathComponent(".macprot-created-steam-dev-cfg") }
    private static var steamUIBackupURL: URL { backupRoot.appendingPathComponent("sp.js.original") }
    private static var steamUIPatchedMarker: URL { backupRoot.appendingPathComponent("sp.js.macprot-patched") }
    private static var steamUIPatchedSnapshotURL: URL { backupRoot.appendingPathComponent("sp.js.macprot-patched.snapshot") }
    private static let nativeCompatibilityGate = ##"(0,h.CI)()&&Rr.push({title:(0,d.we)("#AppProperties_CompatibilityPage")"##
    private static let enabledCompatibilityGate = ##"true&&Rr.push({title:(0,d.we)("#AppProperties_CompatibilityPage")"##

    static var isEnabled: Bool {
        guard let content = try? String(contentsOf: configURL, encoding: .utf8) else { return false }
        return content.components(separatedBy: .newlines).contains(setting)
    }

    static var nativeCompatibilityPageEnabled: Bool {
        guard let source = try? String(contentsOf: steamUIURL, encoding: .utf8) else { return false }
        return source.components(separatedBy: enabledCompatibilityGate).count - 1 == 2
    }

    static func enable() throws {
        do {
            try enableNativeCompatibilityPage()
            guard !isEnabled else { return }
            let fm = FileManager.default
            try fm.createDirectory(at: steamDirectory, withIntermediateDirectories: true)
            try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)
            let existing = try? String(contentsOf: configURL, encoding: .utf8)
            if let existing {
                if !fm.fileExists(atPath: backupURL.path) {
                    try existing.write(to: backupURL, atomically: true, encoding: .utf8)
                }
            } else {
                try "created\n".write(to: createdMarker, atomically: true, encoding: .utf8)
            }
            var content = existing ?? ""
            if !content.isEmpty && !content.hasSuffix("\n") { content += "\n" }
            content += setting + "\n"
            try "added\n".write(to: addedMarker, atomically: true, encoding: .utf8)
            try content.write(to: configURL, atomically: true, encoding: .utf8)
        } catch {
            _ = try? restoreNativeCompatibilityPage()
            throw error
        }
    }

    @discardableResult
    static func disable() throws -> Bool {
        let nativeUIRestored = try restoreNativeCompatibilityPage()
        let fm = FileManager.default
        guard fm.fileExists(atPath: addedMarker.path),
              let content = try? String(contentsOf: configURL, encoding: .utf8) else { return nativeUIRestored }
        let lines = content.components(separatedBy: .newlines).filter { $0 != setting }
        var cleaned = lines.joined(separator: "\n")
        while cleaned.hasSuffix("\n") { cleaned.removeLast() }
        if fm.fileExists(atPath: createdMarker.path) && cleaned.isEmpty {
            try fm.removeItem(at: configURL)
            try? fm.removeItem(at: createdMarker)
        } else {
            try cleaned.write(to: configURL, atomically: true, encoding: .utf8)
        }
        try? fm.removeItem(at: addedMarker)
        return nativeUIRestored
    }

    private static func enableNativeCompatibilityPage() throws {
        var source = try String(contentsOf: steamUIURL, encoding: .utf8)
        let enabledCount = source.components(separatedBy: enabledCompatibilityGate).count - 1
        if enabledCount == 2 {
            let currentOriginal = source.replacingOccurrences(of: enabledCompatibilityGate, with: nativeCompatibilityGate)
            guard currentOriginal.components(separatedBy: nativeCompatibilityGate).count - 1 == 2 else {
                throw SteamConfigError.unsupportedSteamUI(matches: enabledCount)
            }
            let fm = FileManager.default
            try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)
            // Steam may update sp.js while preserving the patched expressions.
            // Reconstruct a backup from that current file to avoid restoring an
            // older Steam build later.
            try currentOriginal.write(to: steamUIBackupURL, atomically: true, encoding: .utf8)
            try source.write(to: steamUIPatchedSnapshotURL, atomically: true, encoding: .utf8)
            try "native Compatibility tab enabled\n".write(to: steamUIPatchedMarker, atomically: true, encoding: .utf8)
            return
        }
        let matches = source.components(separatedBy: nativeCompatibilityGate).count - 1
        guard matches == 2 else {
            throw SteamConfigError.unsupportedSteamUI(matches: matches)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)
        // Steam may replace sp.js during a client update. Back up that new
        // unpatched version before applying our change again.
        try source.write(to: steamUIBackupURL, atomically: true, encoding: .utf8)
        source = source.replacingOccurrences(of: nativeCompatibilityGate, with: enabledCompatibilityGate)
        guard source.components(separatedBy: enabledCompatibilityGate).count - 1 == 2 else {
            throw SteamConfigError.unsupportedSteamUI(matches: matches)
        }
        // Record the exact rollback point before changing Steam's live file.
        try source.write(to: steamUIPatchedSnapshotURL, atomically: true, encoding: .utf8)
        try "native Compatibility tab enabled\n".write(to: steamUIPatchedMarker, atomically: true, encoding: .utf8)
        try source.write(to: steamUIURL, atomically: true, encoding: .utf8)
    }

    private static func restoreNativeCompatibilityPage() throws -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: steamUIPatchedMarker.path) else { return true }
        guard let current = try? String(contentsOf: steamUIURL, encoding: .utf8),
              let original = try? String(contentsOf: steamUIBackupURL, encoding: .utf8),
              let snapshot = try? String(contentsOf: steamUIPatchedSnapshotURL, encoding: .utf8) else { return false }
        let patchedCount = current.components(separatedBy: enabledCompatibilityGate).count - 1
        let originalCount = original.components(separatedBy: nativeCompatibilityGate).count - 1
        if current == snapshot && patchedCount == 2 && originalCount == 2 {
            try original.write(to: steamUIURL, atomically: true, encoding: .utf8)
            try? fm.removeItem(at: steamUIPatchedMarker)
            try? fm.removeItem(at: steamUIPatchedSnapshotURL)
            try? fm.removeItem(at: steamUIBackupURL)
            return true
        } else if patchedCount == 0 {
            // Steam has already installed a new UI. Leave it intact.
            try? fm.removeItem(at: steamUIPatchedMarker)
            try? fm.removeItem(at: steamUIPatchedSnapshotURL)
            try? fm.removeItem(at: steamUIBackupURL)
            return true
        }
        // The file changed after MacProt patched it. Preserve both the live
        // Steam UI and the backup so this version is never overwritten.
        return false
    }
}

private enum SteamConfigError: LocalizedError {
    case unsupportedSteamUI(matches: Int)
    var errorDescription: String? {
        switch self {
        case let .unsupportedSteamUI(matches):
            return "Esta versión de Steam cambió su UI (se encontraron \(matches) puntos de entrada). No se parcheó Propiedades. Actualiza MacProt para esa versión de Steam."
        }
    }
}
