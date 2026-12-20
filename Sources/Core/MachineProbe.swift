import Foundation

/// Lee el hardware real: GPU (IORegistry vía system_profiler), kexts de NullMoth,
/// boot-args de NVRAM, el ICD NVK y, si se permite, la EFI/OpenCore en solo lectura.
enum MachineProbe {

    /// ICD MoltenVK empaquetado con la app/runtime; solo compatibilidad de desarrollo usa sistema.
    static let defaultICD: String = {
        let fm = FileManager.default
        let exe = CommandLine.arguments.first ?? ""
        let exeDir = ((exe as NSString).resolvingSymlinksInPath as NSString).deletingLastPathComponent
        let bundled: [String] = [
            Bundle.main.resourceURL?.appendingPathComponent("Vulkan/MoltenVK_icd.json").path,
            (exeDir as NSString).appendingPathComponent("../Resources/Vulkan/MoltenVK_icd.json"),
            (exeDir as NSString).appendingPathComponent("Vulkan/MoltenVK_icd.json")
        ].compactMap { $0 }
        if let path = bundled.first(where: { fm.fileExists(atPath: $0) }) { return path }
        let candidates = [
            "/usr/local/share/vulkan/icd.d/MoltenVK_icd.json",
            "/opt/homebrew/share/vulkan/icd.d/MoltenVK_icd.json",
            "/opt/homebrew/etc/vulkan/icd.d/MoltenVK_icd.json",
            "/usr/local/etc/vulkan/icd.d/MoltenVK_icd.json",
            NSHomeDirectory() + "/.local/share/vulkan/icd.d/MoltenVK_icd.json",
        ]
        for c in candidates where fm.fileExists(atPath: c) { return c }
        return candidates[0]
    }()
    static let metalPlugin = "/Library/GPUBundles/NVMTLDriver.bundle"
    static let forkRuntime = "/Library/GPUBundles/nvmtl/wine"

    private static func supportDir(_ settings: AppSettings) -> String { settings.supportRoot }
    private static func efiCacheDir(_ settings: AppSettings) -> String { supportDir(settings) + "/EFI" }

    /// - allowPrivilegedPrompt: pide contraseña para montar la EFI **en solo lectura**.
    static func probe(mountEFI: Bool = true,
                      allowPrivilegedPrompt: Bool = false,
                      settings: AppSettings = AppSettings(),
                      externalConfigPath: String? = nil) -> MachineProfile {
        var p = MachineProfile()

        p.macOSVersion = shellRun("/usr/bin/sw_vers", args: ["-productVersion"]).stdout.trim()
        p.architecture = shellRun("/usr/bin/uname", args: ["-m"]).stdout.trim()
        p.cpuModel = shellRun("/usr/sbin/sysctl", args: ["-n", "machdep.cpu.brand_string"]).stdout.trim()
        p.modelIdentifier = shellRun("/usr/sbin/sysctl", args: ["-n", "hw.model"]).stdout.trim()
        p.isIntelCPU = p.architecture == "x86_64"

        let boot = shellRun("/usr/sbin/nvram", args: ["boot-args"])
        if boot.ok {
            p.bootArgs = boot.stdout.replacingOccurrences(of: "boot-args\t", with: "").trim()
        }

        let kexts = shellRun("/usr/sbin/kextstat", args: [])
        let all = kexts.stdout.components(separatedBy: "\n")
        let nm = all.compactMap { line -> String? in
            guard let range = line.range(of: "com.nullmoth.") else { return nil }
            let rest = line[range.lowerBound...]
            return String(rest.split(whereSeparator: { $0.isWhitespace }).first ?? "")
        }
        p.nullMothKexts = Array(Set(nm)).sorted()
        if let first = nm.first,
           let version = shellRun("/usr/bin/defaults",
                                  args: ["read", "/Library/Extensions/\(first).kext/Contents/Info",
                                         "CFBundleShortVersionString"]).stdout.trim().nonEmpty() {
            p.nullMothVersion = version
        } else if let l = all.first(where: { $0.contains("com.nullmoth.") }),
                  let a = l.range(of: "("),
                  let b = l.range(of: ")", options: [], range: a.upperBound..<l.endIndex) {
            p.nullMothVersion = String(l[a.upperBound..<b.lowerBound])
        }

        if let data = shellRun("/usr/sbin/system_profiler",
                               args: ["SPDisplaysDataType", "-json"]).stdout.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let gpus = json["SPDisplaysDataType"] as? [[String: Any]] {
            let sorted = gpus.sorted { a, b in
                "\(a["_name"] ?? "")".uppercased().contains("NVIDIA")
                    && !"\(b["_name"] ?? "")".uppercased().contains("NVIDIA")
            }
            if let gpu = sorted.first {
                p.gpuName = "\(gpu["_name"] ?? "—")"
                p.gpuVendorID = "\(gpu["spdisplays_vendor"] ?? gpu["sppci_vendor"] ?? "—")"
                p.gpuDeviceID = "\(gpu["spdisplays_device-id"] ?? gpu["sppci_device-id"] ?? "—")"
                p.metalSupport = "\(gpu["spdisplays_mtlgpufamilysupport"] ?? "—")"
            }
        }

        // ICD Vulkan nativo de NullMoth (la ruta que sustituye a MoltenVK).
        if let text = readText(defaultICD),
           let data = text.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let icd = json["ICD"] as? [String: Any] {
            p.nvkFound = true
            p.nvkICDPath = defaultICD
            p.nvkAPIVersion = "\(icd["api_version"] ?? "—")"
            p.nvkLibrary = "\(icd["library_path"] ?? "—")"
        }
        p.metalPluginFound = FileManager.default.fileExists(atPath: metalPlugin)
        p.forkRuntimeFound = FileManager.default.fileExists(atPath: forkRuntime)

        if mountEFI {
            probeEFI(&p, allowPrivilegedPrompt: allowPrivilegedPrompt,
                     settings: settings, externalConfigPath: externalConfigPath)
        }
        return p
    }

    // MARK: - EFI / OpenCore (solo lectura)

    private static func probeEFI(_ p: inout MachineProfile,
                                 allowPrivilegedPrompt: Bool,
                                 settings: AppSettings,
                                 externalConfigPath: String?) {
        let dev = efiDevice()
        if let dev { p.efiDisk = dev }

        var roots: [String] = []
        let home = NSHomeDirectory()
        // Rutas conocidas de este equipo, en solo lectura, para no pedir contraseña al abrir.
        let known: [String] = [
            "\(home)/Documents/EFI/OC/config.plist",
            "\(home)/Desktop/Respaldo-USB-MACOS/EFI/OC/config.plist"
        ]
        let external = externalConfigPath?.trim() ?? ""
        let configured = settings.efiConfigPath.trim()
        for candidate in [external, configured] + known where !candidate.isEmpty &&
            FileManager.default.fileExists(atPath: candidate) {
            if (candidate as NSString).lastPathComponent.lowercased() == "config.plist" {
                p.efiConfigPath = candidate
                parseConfig(candidate, into: &p)
                break
            }
        }
        let siblingCache = "\(home)/Library/Application Support/BlenderNVMTL/EFI"
        if let cached = try? FileManager.default.contentsOfDirectory(atPath: siblingCache), !cached.isEmpty {
            roots.append(siblingCache)
        }

        if let mounted = efiMountPoint(dev) {
            p.efiMountPath = mounted
            roots.append(mounted)
        }
        let cache = efiCacheDir(settings)
        if let cached = try? FileManager.default.contentsOfDirectory(atPath: cache), !cached.isEmpty {
            roots.append(cache)
        }

        if roots.isEmpty, let dev, allowPrivilegedPrompt {
            privilegedEFICopy(device: dev, settings: settings)
            if let cached = try? FileManager.default.contentsOfDirectory(atPath: cache), !cached.isEmpty {
                roots.append(cache)
            }
        }

        guard p.efiConfigPath == nil else { return }
        for root in roots {
            let find = shellRun("/usr/bin/find", args: [root, "-maxdepth", "4", "-iname",
                                                        "*config.plist", "-print"])
            func rank(_ path: String) -> (Int, Int) {
                let name = (path as NSString).lastPathComponent.lowercased()
                return (name == "config.plist" ? 0 : 1, path.count)
            }
            let candidates = find.stdout.components(separatedBy: "\n")
                .filter { !$0.isEmpty }
                .sorted { a, b in
                    let ra = rank(a), rb = rank(b)
                    if ra.0 != rb.0 { return ra.0 < rb.0 }
                    return ra.1 < rb.1
                }
            guard let config = candidates.first(where: { $0.lowercased().contains("opencore") })
                    ?? candidates.first else { continue }
            p.efiConfigPath = config
            parseConfig(config, into: &p)
            break
        }
    }

    private static func efiDevice() -> String? {
        let list = shellRun("/usr/sbin/diskutil", args: ["list", "-plist"])
        guard list.ok,
              let data = list.stdout.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let disks = plist["AllDisksAndPartitions"] as? [[String: Any]] else { return nil }
        for disk in disks {
            guard let partitions = disk["Partitions"] as? [[String: Any]] else { continue }
            for part in partitions {
                guard "\(part["Content"] ?? "")".uppercased() == "EFI" else { continue }
                if let node = part["DeviceNode"] as? String { return node }
                if let id = part["DeviceIdentifier"] as? String { return "/dev/" + id }
            }
        }
        return nil
    }

    private static func efiMountPoint(_ dev: String?) -> String? {
        guard let dev else { return nil }
        let r = shellRun("/usr/sbin/diskutil", args: ["info", "-plist", dev])
        guard r.ok,
              let d = r.stdout.data(using: .utf8),
              let pl = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
              let mp = pl["MountPoint"] as? String, !mp.isEmpty else { return nil }
        return mp
    }

    /// Montaje privilegiado **readOnly**, copia de los config.plist, desmontaje. No escribe en la EFI.
    private static func privilegedEFICopy(device dev: String, settings: AppSettings) {
        let cache = efiCacheDir(settings)
        let support = supportDir(settings)
        try? FileManager.default.createDirectory(atPath: cache, withIntermediateDirectories: true)
        if let old = try? FileManager.default.contentsOfDirectory(atPath: cache) {
            for name in old { try? FileManager.default.removeItem(atPath: cache + "/" + name) }
        }
        let script = """
        #!/bin/bash
        set -e
        DEV=\(shQuote(dev))
        DEST=\(shQuote(cache))
        OWNER=\(shQuote(NSUserName()))
        TMP=$(mktemp -d /private/var/folders/6p/fr2582952kl_k99548hsjd3r0000gn/T/macprot-efi.XXXXXX)
        MP=''
        if /usr/sbin/diskutil mount readOnly "$DEV" >/dev/null 2>&1; then
          MP=$(/usr/sbin/diskutil info -plist "$DEV" | /usr/libexec/PlistBuddy -c 'Print :MountPoint' /dev/stdin 2>/dev/null || true)
          if [ ! -d "$MP" ]; then MP=$(/sbin/mount | /usr/bin/grep -F "$DEV on" | /usr/bin/awk '{print $3}' | /usr/bin/head -1); fi
        fi
        if [ -z "$MP" ] || [ ! -d "$MP" ]; then
          /sbin/mount -t msdos -o ro "$DEV" "$TMP" >/dev/null 2>&1 || { rmdir "$TMP" 2>/dev/null || true; exit 4; }
          MP="$TMP"
        fi
        mkdir -p "$DEST"
        /usr/bin/find "$MP" -maxdepth 4 -iname config.plist -type f -print0 | while IFS= read -r -d '' f; do
          rel=${f#"$MP"/}
          n=$(/bin/echo "$rel" | /usr/bin/tr '/' '_')
          /bin/cp "$f" "$DEST/$n"
        done
        /usr/sbin/chown -R "$OWNER:$(/usr/bin/id -gn "$OWNER")" "$DEST" 2>/dev/null || true
        if [ "$MP" = "$TMP" ]; then /sbin/umount "$TMP" >/dev/null 2>&1 || true
        else /usr/sbin/diskutil unmount "$DEV" >/dev/null 2>&1 || true; fi
        rmdir "$TMP" 2>/dev/null || true
        """
        let path = support + "/read-efi.sh"
        try? writeText(script, to: path)
        makeExecutable(path)
        let result = shellRun("/usr/bin/osascript",
                              args: ["-e", "do shell script \"bash \(shQuote(path))\" with administrator privileges"])
        try? writeText("code=\(result.code)\nstdout=\(result.stdout)\nstderr=\(result.stderr)\n",
                       to: support + "/efi-read.log")
    }

    private static func parseConfig(_ path: String, into p: inout MachineProfile) {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let pl = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any] else { return }
        if let nvram = pl["NVRAM"] as? [String: Any],
           let add = nvram["Add"] as? [String: Any] {
            for (_, value) in add {
                guard let dict = value as? [String: Any],
                      let args = dict["boot-args"] as? String else { continue }
                p.efiBootArgs = args
                break
            }
        }
    }
}

private extension String {
    func trim() -> String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func nonEmpty() -> String? { isEmpty ? nil : self }
}
