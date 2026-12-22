import Foundation

// MARK: - Versiones de Proton

enum ProtonFamily: String, Codable, CaseIterable {
    case ge
    case valve

    var label: String {
        switch self {
        case .ge: return "GE-Proton"
        case .valve: return "Proton (Valve)"
        }
    }
}

struct ProtonRelease: Identifiable, Hashable, Codable {
    let tag: String
    let family: ProtonFamily
    let title: String
    let publishedAt: Date?
    let tarballURL: String?
    let checksumURL: String?
    let sizeBytes: Int64?

    var id: String { "\(family.rawValue)/\(tag)" }
    var displayName: String { title.isEmpty ? tag : title }

    /// Los parches de GE-Proton sólo existen en el repo de GloriousEggroll.
    var hasGEPatchTree: Bool { family == .ge }

    var sizeLabel: String {
        guard let n = sizeBytes, n > 0 else { return "—" }
        return String(format: "%.0f MB", Double(n) / 1_000_000.0)
    }

    /// Nombre de la versión en la que se basa MacProton (GE-Proton11-14, Proton 11.0-3…).
    /// GitHub publica `name: "GE-Proton11-14 Released"`; el tag es el nombre original del Proton.
    var baseName: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if family == .ge { return tag }
        if family == .valve, t == tag, tag.lowercased().hasPrefix("proton-") {
            return "Proton " + tag.dropFirst("proton-".count)
        }
        let clean = t.hasSuffix(" Released") ? String(t.dropLast(" Released".count)) : t
        return clean.isEmpty ? tag : clean
    }
}

// MARK: - Perfil de la máquina

struct MachineProfile: Codable {
    var probedAt: Date = Date()
    var cpuModel: String = "—"
    var isIntelCPU: Bool = false
    var macOSVersion: String = "—"
    var architecture: String = "—"
    var modelIdentifier: String = "—"

    var gpuName: String = "—"
    var gpuVendorID: String = "—"
    var gpuDeviceID: String = "—"
    var metalSupport: String = "—"

    var nullMothVersion: String = "—"
    var nullMothKexts: [String] = []
    var bootArgs: String = "—"

    var nvkICDPath: String = "/Library/GPUBundles/nvmtl/nvk_icd.json"
    var nvkFound: Bool = false
    var nvkAPIVersion: String = "—"
    var nvkLibrary: String = "—"
    var metalPluginFound: Bool = false
    var forkRuntimeFound: Bool = false

    var efiDisk: String = "—"
    var efiMountPath: String?
    var efiBootArgs: String?
    var efiConfigPath: String?

    var detectedNVMTL: Bool { nullMothVersion != "—" || !nullMothKexts.isEmpty }
    var detectedNVIDIA: Bool {
        gpuVendorID.lowercased().contains("10de") || gpuName.uppercased().contains("NVIDIA")
    }
    var hasNVK: Bool { nvkFound && metalPluginFound }

    /// boot-args que NullMoth necesita para framebuffer/aceleración.
    var bootArgsOK: Bool {
        let b = (bootArgs + " " + (efiBootArgs ?? "")).lowercased()
        return b.contains("nvfb=1") && b.contains("nvaccel=1")
    }
}

// MARK: - Grupos de parches

enum PatchGroupID: String, Codable, CaseIterable, Identifiable {
    case inputSteam
    case inputHaptic
    case gameFixes
    case protonCore
    case videoRework
    case nvkBridge

    var id: String { rawValue }
}

enum PatchKind: String, Codable {
    case input
    case core
    case video
    case gpu
}

struct PatchGroup: Codable, Identifiable {
    let id: PatchGroupID
    let title: String
    let summary: String
    let kind: PatchKind
    /// Ruta dentro del repo de GE-Proton; nil si es un parche propio de MacProt.
    let repoPath: String?
    let reference: String?

    var isBuiltIn: Bool { repoPath == nil }
}

struct GroupCheck: Codable, Identifiable {
    var groupID: PatchGroupID
    var state: PatchState
    var detail: String
    var patchCount: Int = 0
    var checkedAt: Date?
    var id: String { groupID.rawValue }
    var isGreen: Bool { state == .applicable || state == .alreadyApplied }
}

enum PatchState: String, Codable {
    case unknown
    case checking
    case applicable
    case alreadyApplied
    case incompatible

    var isGreen: Bool { self == .applicable || self == .alreadyApplied }

    var symbol: String {
        switch self {
        case .applicable: return "checkmark.circle.fill"
        case .alreadyApplied: return "checkmark.circle"
        case .incompatible: return "xmark.circle.fill"
        case .checking: return "arrow.triangle.2.circlepath"
        case .unknown: return "questionmark.circle"
        }
    }

    var label: String {
        switch self {
        case .applicable: return "Parches disponibles"
        case .alreadyApplied: return "Ya incluido arriba"
        case .incompatible: return "No disponible"
        case .checking: return "Comprobando…"
        case .unknown: return "Sin comprobar"
        }
    }
}

// MARK: - Estado por versión

struct VersionState: Codable, Identifiable {
    var release: ProtonRelease
    var checks: [PatchGroupID: GroupCheck] = [:]
    var runtimePath: String?
    var lastBuiltAt: Date?

    var id: String { release.id }

    var overall: PatchState {
        guard !checks.isEmpty else { return .unknown }
        if checks.values.contains(where: { $0.state == .checking }) { return .checking }
        if checks.values.contains(where: { $0.state == .incompatible }) { return .incompatible }
        if checks.values.allSatisfy({ $0.state == .alreadyApplied }) { return .alreadyApplied }
        return .applicable
    }
}

// MARK: - Runtimes y juegos

struct InstalledRuntime: Codable, Identifiable {
    let tag: String
    let path: String
    let installedAt: Date
    let groups: [PatchGroupID]
    var wineSourceURL: String?
    var wineCommit: String?
    var wineStagingCommit: String?

    var id: String { tag }

    enum CodingKeys: String, CodingKey {
        case tag, path, installedAt, groups, wineSourceURL, wineCommit, wineStagingCommit
    }

    init(tag: String, path: String, installedAt: Date, groups: [PatchGroupID],
         wineSourceURL: String? = nil, wineCommit: String? = nil, wineStagingCommit: String? = nil) {
        self.tag = tag
        self.path = path
        self.installedAt = installedAt
        self.groups = groups
        self.wineSourceURL = wineSourceURL
        self.wineCommit = wineCommit
        self.wineStagingCommit = wineStagingCommit
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tag = try c.decode(String.self, forKey: .tag)
        path = try c.decode(String.self, forKey: .path)
        installedAt = try c.decode(Date.self, forKey: .installedAt)
        groups = try c.decode([PatchGroupID].self, forKey: .groups)
        wineSourceURL = try c.decodeIfPresent(String.self, forKey: .wineSourceURL)
        wineCommit = try c.decodeIfPresent(String.self, forKey: .wineCommit)
        wineStagingCommit = try c.decodeIfPresent(String.self, forKey: .wineStagingCommit)
    }
}

// MARK: - Integración con launchers (Heroic / Steam / etc.)

enum LauncherKind: String, Codable, CaseIterable, Identifiable {
    case heroic
    case steam
    case notproton

    var id: String { rawValue }
    var label: String {
        switch self {
        case .heroic: return "Heroic Games Launcher"
        case .steam: return "Steam"
        case .notproton: return "NotProton"
        }
    }
    var icon: String {
        switch self {
        case .heroic: return "gamecontroller"
        case .steam: return "circle.circle"
        case .notproton: return "app.badge"
        }
    }
}

struct DetectedLauncher: Codable, Identifiable {
    let id: String
    let kind: LauncherKind
    let label: String
    let appPath: String?
    let dataPath: String
    /// Carpeta donde se crea `MacProton - <base>`; se crea si no existe.
    let toolsRoot: String
    let detail: String
    let present: Bool

    var toolsRootExists: Bool { FileManager.default.fileExists(atPath: toolsRoot) }
    var canInstall: Bool { present || toolsRootExists }
}

struct InstalledMacProtonTool: Codable, Identifiable {
    let launcherID: String
    let name: String
    let baseName: String
    let path: String
    let runtimePath: String
    let installedAt: Date

    var id: String { path }
}

struct LauncherInstallResult: Codable, Identifiable {
    let launcherID: String
    let launcherLabel: String
    let toolPath: String
    let ok: Bool
    let message: String

    var id: String { launcherID }
}

enum LauncherError: Error, LocalizedError {
    case noRuntime(String)
    case missingWine(String)
    case notMacProton(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noRuntime(let tag): return "No hay un runtime compilado para \(tag). Compílalo primero."
        case .missingWine(let p): return "No se encontró Wine en el runtime \(p)."
        case .notMacProton(let p): return "\(p) no fue creado por MacProt; no se borrará."
        case .failed(let m): return m
        }
    }
}

enum LaunchBackend: String, Codable, CaseIterable, Identifiable {
    case native
    case systemWine
    case forkNVK
    case vm

    var id: String { rawValue }
    var label: String {
        switch self {
        case .native: return "Nativo (Wine parcheado + NVK)"
        case .systemWine: return "Wine del sistema + NVK"
        case .forkNVK: return "Fork HighDelay (si está instalado)"
        case .vm: return "VM Linux con Proton real"
        }
    }
}

struct GameProfile: Codable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var exePath: String
    var prefixPath: String
    var runtimeTag: String
    var backend: LaunchBackend
    var arguments: String = ""
    var envExtra: String = ""
    /// Nombre del preset aplicado (solo informativo).
    var preset: String = ""
    /// Forzar PROTON_ENABLE_HIDRAW=1 (mandos en macOS). Recomendado.
    var enableHidraw: Bool = true
    /// DXVK HUD (ej. "fps", "devinfo,fps" o vacío).
    var dxvkHud: String = ""
    /// Forzar sincronización (esync) — experimental en macOS.
    var esync: Bool = false
    /// Registrar log en el prefijo (WINEDEBUG=+seh por defecto si vacío).
    var logToPrefix: Bool = false
    var createdAt: Date = Date()

    var launchScriptPath: String {
        "\(prefixPath)/macprot-launch.command"
    }
}

struct GamePreset: Identifiable {
    let id: String
    let name: String
    let note: String
    let arguments: String
    let envExtra: String
    let dxvkHud: String
    let enableHidraw: Bool

    static let all: [GamePreset] = [
        GamePreset(id: "generic", name: "Genérico (DXVK/NVK)",
                   note: "Valores seguros por defecto para juegos Windows en MacProt/NVK.",
                   arguments: "", envExtra: "", dxvkHud: "", enableHidraw: true),
        GamePreset(id: "breadandfred", name: "Bread & Fred (Epic/Heroic)",
                   note: "Co-op local; requiere PROTON_ENABLE_HIDRAW=1. Un mando por jugador.",
                   arguments: "", envExtra: "PROTON_ENABLE_HIDRAW=1", dxvkHud: "", enableHidraw: true),
        GamePreset(id: "redmatch2", name: "Redmatch 2 (Steam/Epic)",
                   note: "Shooter Unity. Usa DXVK por defecto; si hay stutter probar sin HUD y con -force-d3d11. No se lanza automáticamente.",
                   arguments: "-force-d3d11", envExtra: "PROTON_ENABLE_HIDRAW=1 DXVK_ASYNC=1", dxvkHud: "", enableHidraw: true),
        GamePreset(id: "unity-d3d11", name: "Unity (forzar D3D11)",
                   note: "Para juegos Unity que fallan con D3D12/vkd3d: fuerza D3D11.",
                   arguments: "-force-d3d11", envExtra: "", dxvkHud: "", enableHidraw: true),
        GamePreset(id: "ue4-d3d11", name: "Unreal Engine (D3D11 estable)",
                   note: "Útil si el juego UE falla con DX12; DXVK sobre NVK.",
                   arguments: "-dx11", envExtra: "", dxvkHud: "", enableHidraw: true),
    ]

    static func byID(_ id: String) -> GamePreset? { all.first { $0.id == id } }
}

// MARK: - Ajustes y persistencia

struct AppSettings: Codable {
    var supportRoot: String = "\(NSHomeDirectory())/Library/Application Support/MacProt"
    var sourceRoot: String = "\(NSHomeDirectory())/MacProt/Sources"
    var buildRoot: String = "\(NSHomeDirectory())/MacProt/Builds"
    var runtimeRoot: String = "\(NSHomeDirectory())/Library/Application Support/MacProt/Runtimes"
    var efiConfigPath: String = ""

    var gitPath: String = "/usr/local/bin/git"
    var cmakePath: String = "/usr/local/bin/cmake"
    var ninjaPath: String = "/usr/local/bin/ninja"
    var patchPath: String = "/usr/bin/patch"
    var jobs: Int = 6

    /// Repositorio Wine desde el que se clona el commit indicado por el gitlink
    /// del tag GE-Proton seleccionado. La rama/ref manual ya no se usa: cada
    /// versión de Proton fija su propio commit de Wine.
    var wineSourceURL: String = "https://github.com/ValveSoftware/wine.git"
    var wineSourceRef: String = ""
    var wineSystemPath: String = ""

    var backend: LaunchBackend = .native
    var selectedGroups: [PatchGroupID] = [.inputSteam, .inputHaptic, .gameFixes, .nvkBridge]
    var checkOnLaunch: Bool = true
    var showOnlyGE: Bool = false

    enum CodingKeys: String, CodingKey {
        case supportRoot, sourceRoot, buildRoot, runtimeRoot, efiConfigPath
        case gitPath, cmakePath, ninjaPath, patchPath, jobs
        case wineSourceURL, wineSourceRef, wineSystemPath
        case backend, selectedGroups, checkOnLaunch, showOnlyGE
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        supportRoot = try c.decodeIfPresent(String.self, forKey: .supportRoot) ?? d.supportRoot
        sourceRoot = try c.decodeIfPresent(String.self, forKey: .sourceRoot) ?? d.sourceRoot
        buildRoot = try c.decodeIfPresent(String.self, forKey: .buildRoot) ?? d.buildRoot
        runtimeRoot = try c.decodeIfPresent(String.self, forKey: .runtimeRoot) ?? d.runtimeRoot
        efiConfigPath = try c.decodeIfPresent(String.self, forKey: .efiConfigPath) ?? ""
        gitPath = try c.decodeIfPresent(String.self, forKey: .gitPath) ?? d.gitPath
        cmakePath = try c.decodeIfPresent(String.self, forKey: .cmakePath) ?? d.cmakePath
        ninjaPath = try c.decodeIfPresent(String.self, forKey: .ninjaPath) ?? d.ninjaPath
        patchPath = try c.decodeIfPresent(String.self, forKey: .patchPath) ?? d.patchPath
        jobs = try c.decodeIfPresent(Int.self, forKey: .jobs) ?? d.jobs
        wineSourceURL = try c.decodeIfPresent(String.self, forKey: .wineSourceURL) ?? d.wineSourceURL
        wineSourceRef = try c.decodeIfPresent(String.self, forKey: .wineSourceRef) ?? d.wineSourceRef
        wineSystemPath = try c.decodeIfPresent(String.self, forKey: .wineSystemPath) ?? ""
        backend = try c.decodeIfPresent(LaunchBackend.self, forKey: .backend) ?? d.backend
        selectedGroups = try c.decodeIfPresent([PatchGroupID].self, forKey: .selectedGroups) ?? d.selectedGroups
        checkOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .checkOnLaunch) ?? d.checkOnLaunch
        showOnlyGE = try c.decodeIfPresent(Bool.self, forKey: .showOnlyGE) ?? d.showOnlyGE
    }
}

struct PersistedState: Codable {
    var settings: AppSettings = AppSettings()
    var versions: [String: VersionState] = [:]
    var runtimes: [InstalledRuntime] = []
    var games: [GameProfile] = []
    var machine: MachineProfile?
}

struct JobProgress: Identifiable {
    let id = UUID()
    var title: String = ""
    var detail: String = ""
    var fraction: Double = 0
    var isRunning: Bool = false
    var finishedOK: Bool?
}

struct PatchApplyResult: Codable {
    var applied: [String] = []
    var skipped: [String] = []
    var failed: [String] = []
}
