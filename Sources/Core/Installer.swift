import Foundation

enum Installer {

    static func wineBinary(in runtime: String) -> String? {
        for name in ["wine64", "wine"] {
            let p = runtime + "/bin/" + name
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    /// Crea el envoltorio que configura el ICD Vulkan (preferencia MoltenVK) para DXVK/vkd3d y escribe los metadatos.
    @discardableResult
    static func installRuntime(tag: String, path: String, groups: [PatchGroup],
                               wineSourceURL: String? = nil, wineCommit: String? = nil,
                               wineStagingCommit: String? = nil) -> InstalledRuntime {
        let bin = path + "/bin"
        try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)

        let icd = "$SELF_DIR/Vulkan/MoltenVK_icd.json"
        let wine = wineBinary(in: path) ?? "\(bin)/wine64"
        let script = """
        #!/bin/bash
        # Generado por MacProt. Vulkan empaquetado (MoltenVK) -> Metal.
        set -u
        SELF_DIR="$(cd "$(dirname "$0")/.." && pwd)"
        export VK_ICD_FILENAMES="${VK_ICD_FILENAMES:-$SELF_DIR/Vulkan/MoltenVK_icd.json}"
        export VK_DRIVER_FILES="${VK_DRIVER_FILES:-$VK_ICD_FILENAMES}"
        export DYLD_LIBRARY_PATH="$SELF_DIR/lib/macprot-deps:$SELF_DIR/Vulkan:$SELF_DIR/Vulkan/Frameworks${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
        unset DYLD_INSERT_LIBRARIES
        export WINEDEBUG="${WINEDEBUG:--all}"
        # macOS: winebus descarta los gamepads del bus IOHID como hidraw salvo
        # que PROTON_ENABLE_HIDRAW lo autorice; sin esto XInput no ve el mando.
        export PROTON_ENABLE_HIDRAW="${PROTON_ENABLE_HIDRAW:-1}"
        # Datos de Wine relativos al runtime (reubicable dentro del DMG/app).
        export WINEDATADIR="${WINEDATADIR:-$SELF_DIR/share/wine}"
        # GStreamer/video empaquetado dentro del runtime (opcional).
        if [ -d "$SELF_DIR/lib/gstreamer-1.0" ]; then
          export GST_PLUGIN_SYSTEM_PATH="${GST_PLUGIN_SYSTEM_PATH:-$SELF_DIR/lib/gstreamer-1.0}"
          export GST_PLUGIN_SCANNER="${GST_PLUGIN_SCANNER:-$SELF_DIR/libexec/gstreamer-1.0/gst-plugin-scanner}"
        fi
        if [ -z "${WINEPREFIX:-}" ]; then WINEPREFIX="$SELF_DIR/prefix"; fi
        export WINEPREFIX
        exec "$SELF_DIR/bin/$(basename \(shQuote(wine)))" "$@"
        """
        let envPath = bin + "/macprot-env.sh"
        try? writeText(script, to: envPath)
        makeExecutable(envPath)

        var meta: [String: Any] = [
            "tag": tag,
            "installedAt": ISO8601DateFormatter().string(from: Date()),
            "groups": groups.map { $0.id.rawValue },
            "icd": icd,
            "wine": wine
        ]
        if let wineSourceURL { meta["wineSourceURL"] = wineSourceURL }
        if let wineCommit { meta["wineCommit"] = wineCommit }
        if let wineStagingCommit { meta["wineStagingCommit"] = wineStagingCommit }
        if let data = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted]) {
            try? data.write(to: URL(fileURLWithPath: path + "/MacProtInfo.json"), options: .atomic)
        }

        return InstalledRuntime(tag: tag, path: path, installedAt: Date(), groups: groups.map { $0.id },
                                wineSourceURL: wineSourceURL, wineCommit: wineCommit, wineStagingCommit: wineStagingCommit)
    }

    /// Busca runtimes en la ruta configurada y, además, junto a la app/CLI
    /// (para DMG autocontenido) y en ubicaciones comunes.
    static func runtimeSearchRoots(configured: String) -> [String] {
        var roots = [configured]
        let fm = FileManager.default
        // Junto al .app: MacProt Manager.app/../Runtimes
        if let bundle = Bundle.main.bundlePath as String? {
            let besideApp = ((bundle as NSString).deletingLastPathComponent as NSString).appendingPathComponent("Runtimes")
            roots.append(besideApp)
            let inside = (bundle as NSString).appendingPathComponent("Contents/Resources/Runtimes")
            roots.append(inside)
        }
        // Junto al ejecutable (CLI / build/)
        let exe = CommandLine.arguments.first ?? ""
        if !exe.isEmpty {
            let exeDir = ((exe as NSString).resolvingSymlinksInPath as NSString).deletingLastPathComponent
            roots.append((exeDir as NSString).appendingPathComponent("Runtimes"))
            roots.append(((exeDir as NSString).deletingLastPathComponent as NSString).appendingPathComponent("Runtimes"))
        }
        // Soporte de usuario (default)
        roots.append("\(NSHomeDirectory())/Library/Application Support/MacProt/Runtimes")
        var seen = Set<String>()
        return roots.filter { p in
            let rp = (p as NSString).standardizingPath
            if seen.contains(rp) { return false }
            seen.insert(rp)
            return fm.fileExists(atPath: rp)
        }
    }

    static func listRuntimes(root: String) -> [InstalledRuntime] {
        let fm = FileManager.default
        var byTag: [String: InstalledRuntime] = [:]
        for search in runtimeSearchRoots(configured: root) {
            guard let names = try? fm.contentsOfDirectory(atPath: search) else { continue }
            for name in names {
                let dir = search + "/" + name
                guard fm.fileExists(atPath: dir + "/MacProtInfo.json") else { continue }
                var installed = Date()
                var groups: [PatchGroupID] = []
                var wineSourceURL: String?
                var wineCommit: String?
                var wineStagingCommit: String?
                if let data = try? Data(contentsOf: URL(fileURLWithPath: dir + "/MacProtInfo.json")),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let s = json["installedAt"] as? String { installed = isoDate(s) ?? Date() }
                    if let gs = json["groups"] as? [String] {
                        groups = gs.compactMap(PatchGroupID.init(rawValue:))
                    }
                    wineSourceURL = json["wineSourceURL"] as? String
                    wineCommit = json["wineCommit"] as? String
                    wineStagingCommit = json["wineStagingCommit"] as? String
                }
                let rt = InstalledRuntime(tag: name, path: dir, installedAt: installed, groups: groups,
                                          wineSourceURL: wineSourceURL, wineCommit: wineCommit, wineStagingCommit: wineStagingCommit)
                // Preferir el instalado en el directorio configurado del usuario.
                if byTag[name] == nil || search == (root as NSString).standardizingPath {
                    byTag[name] = rt
                }
            }
        }
        return byTag.values.sorted { $0.installedAt > $1.installedAt }
    }

    static func removeRuntime(_ runtime: InstalledRuntime) throws {
        try FileManager.default.removeItem(atPath: runtime.path)
    }
}
