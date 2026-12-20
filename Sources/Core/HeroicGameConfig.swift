import Foundation

enum HeroicGameConfig {
    /// Heroic 2.22.4 calls .find on this historically misspelled field.
    /// Repair only configurations using a MacProton Wine tool.
    static func repairMissingEnvironmentOptions() throws -> Int {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/heroic/GamesConfig")
        guard fm.fileExists(atPath: root.path) else { return 0 }
        let backupRoot = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MacProt/Backups/Heroic")
        var count = 0
        for file in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
            let original = try Data(contentsOf: file)
            guard var object = try JSONSerialization.jsonObject(with: original) as? [String: Any] else { continue }
            var changed = false
            for key in Array(object.keys) {
                guard var settings = object[key] as? [String: Any],
                      let wine = settings["wineVersion"] as? [String: Any],
                      (wine["name"] as? String)?.hasPrefix("MacProton - ") == true,
                      settings["enviromentOptions"] == nil || settings["enviromentOptions"] is NSNull else { continue }
                settings["enviromentOptions"] = []
                object[key] = settings
                changed = true
            }
            guard changed else { continue }
            let updated = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
            try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)
            let backup = backupRoot.appendingPathComponent(file.lastPathComponent + "." + UUID().uuidString + ".bak")
            try original.write(to: backup, options: .atomic)
            try updated.write(to: file, options: .atomic)
            count += 1
        }
        return count
    }
}
