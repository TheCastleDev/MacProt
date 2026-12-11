import Foundation

/// Grupos de parches. Los que tienen `repoPath` se leen del repo de GE-Proton en el tag elegido.
/// `nvkBridge` es propio de MacProt y no viene de GE-Proton.
enum PatchRules {

    static let protonRepo = "GloriousEggroll/proton-ge-custom"

    static let all: [PatchGroup] = [
        PatchGroup(id: .inputSteam,
                   title: "Steam Input y fallback",
                   summary: "Parches lsteamclient: Steam Input, perfiles, detección de mando y overlays. Es el grupo que más falta le hace a un Wine suelto.",
                   kind: .input,
                   repoPath: "patches/lsteamclient",
                   reference: "https://github.com/GloriousEggroll/proton-ge-custom"),
        PatchGroup(id: .inputHaptic,
                   title: "XInput / hidraw / mando",
                   summary: "Parches proton-ds5-haptic: XInput, hidraw, hotplug y rumble de DualSense/Xbox. Clave para input multijugador.",
                   kind: .input,
                   repoPath: "patches/proton-ds5-haptic",
                   reference: "https://github.com/GloriousEggroll/proton-ge-custom"),
        PatchGroup(id: .gameFixes,
                   title: "Foco y fixes por juego",
                   summary: "Parches game-patches: WM_ACTIVATEAPP, multi-launcher, dinput/xinput y correcciones de foco.",
                   kind: .input,
                   repoPath: "patches/game-patches",
                   reference: "https://github.com/GloriousEggroll/proton-ge-custom"),
        PatchGroup(id: .protonCore,
                   title: "Núcleo Proton",
                   summary: "Parches proton/: de-steamify, ntdll/TCS, QPC, FSR del fullscreen hack y hooks de latencia.",
                   kind: .core,
                   repoPath: "patches/proton",
                   reference: "https://github.com/GloriousEggroll/proton-ge-custom"),
        PatchGroup(id: .videoRework,
                   title: "Multimedia GE",
                   summary: "Parches ge-video-rework: decodificación y reproducción de vídeo (Media Foundation).",
                   kind: .video,
                   repoPath: "patches/ge-video-rework",
                   reference: "https://github.com/GloriousEggroll/proton-ge-custom"),
        PatchGroup(id: .nvkBridge,
                   title: "NVK → Metal falso",
                   summary: "Genera el lanzador con VK_ICD_FILENAMES/VK_DRIVER_FILES apuntando al ICD NVK de NullMoth. Sin MoltenVK.",
                   kind: .gpu,
                   repoPath: nil,
                   reference: "/Library/GPUBundles/nvmtl/nvk_icd.json")
    ]

    static func group(_ id: PatchGroupID) -> PatchGroup? { all.first { $0.id == id } }

    static var inputGroups: [PatchGroup] { all.filter { $0.kind == .input } }

    /// Script de preparación que GE-Proton aplica al árbol de Wine antes que los parches sueltos.
    static let protonPrepScript = "patches/protonprep-valve-staging.sh"
}
