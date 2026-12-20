import Foundation

enum BundledBuildTools {
    static func resource(_ name: String) -> URL? {
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("BuildTools/" + name)
        let adjacent = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(name)
        return [bundled, adjacent].compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func prepare(log: @escaping (String) -> Void) throws -> String {
        let fm = FileManager.default
        guard let archive = resource("gnu-tools.tar.gz") else {
            throw BuildError.missingTool("paquete GNU incluido en MacProt")
        }
        let digest = shellRun("/usr/bin/shasum", args: ["-a", "256", archive.path])
        guard digest.ok, let hash = digest.stdout.split(separator: " ").first else {
            throw BuildError.failed("identificar herramientas GNU", digest)
        }
        let parent = URL(fileURLWithPath: NSHomeDirectory() + "/MacProt/Toolchains", isDirectory: true)
        let root = parent.appendingPathComponent("gnu-" + String(hash.prefix(16)), isDirectory: true)
        let ready = root.appendingPathComponent(".ready")
        if fm.fileExists(atPath: ready.path) { return root.path }
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appendingPathComponent(".gnu-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        log("Preparando herramientas GNU incluidas en MacProt…")
        let extract = shellRun("/usr/bin/tar", args: ["-xzf", archive.path, "-C", staging.path]) { log($0) }
        guard extract.ok else { throw BuildError.failed("extraer herramientas GNU", extract) }
        let tree = staging.appendingPathComponent("gnu", isDirectory: true)
        let original = try String(contentsOf: tree.appendingPathComponent("prefix.txt"), encoding: .utf8)
        // GNU scripts contain their installation prefix. Relocate them to the
        // final directory before moving the tree into place.
        if let files = fm.enumerator(at: tree, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]) {
            for case let file as URL in files {
                let props = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard props.isRegularFile == true, props.isSymbolicLink != true,
                      let data = try? Data(contentsOf: file), !data.contains(0),
                      let text = String(data: data, encoding: .utf8), text.contains(original) else { continue }
                let permissions = try fm.attributesOfItem(atPath: file.path)[.posixPermissions]
                try text.replacingOccurrences(of: original, with: root.path)
                    .write(to: file, atomically: true, encoding: .utf8)
                if let permissions { try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path) }
            }
        }
        try Data().write(to: tree.appendingPathComponent(".ready"))
        if fm.fileExists(atPath: root.path) { try fm.removeItem(at: root) }
        try fm.moveItem(at: tree, to: root)
        return root.path
    }
}
