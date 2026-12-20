import Foundation

enum PatchEngine {

    // MARK: - Comprobación remota

    /// Comprueba si el grupo existe en el tag indicado leyendo el árbol de GE-Proton en GitHub.
    static func check(group: PatchGroup, tag: String, machine: MachineProfile, force: Bool = false) -> GroupCheck {
        if group.isBuiltIn {
            let ok = machine.hasNVK
            return GroupCheck(groupID: group.id,
                              state: ok ? .applicable : .incompatible,
                              detail: ok ? "ICD NVK \(machine.nvkAPIVersion) y plugin NVMTL detectados. El lanzador usará \(machine.nvkICDPath)."
                                         : "No se encontraron el ICD NVK o el plugin NVMTL. Revisa el driver NullMoth.",
                              patchCount: ok ? 1 : 0,
                              checkedAt: Date())
        }
        guard let path = group.repoPath else {
            return GroupCheck(groupID: group.id, state: .incompatible, detail: "Sin ruta de parches", checkedAt: Date())
        }
        let url = "https://api.github.com/repos/\(PatchRules.protonRepo)/contents/\(path)?ref=\(tag)"
        do {
            let data = try HTTPCache.shared.data(url: url,
                                                 cacheKey: "contents/\(tag)/\(path)",
                                                 ttl: 6 * 3600,
                                                 force: force)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return GroupCheck(groupID: group.id, state: .incompatible,
                                  detail: "Respuesta inesperada de GitHub", checkedAt: Date())
            }
            let patches = json.compactMap { $0["name"] as? String }.filter { $0.hasSuffix(".patch") }
            return GroupCheck(groupID: group.id,
                              state: patches.isEmpty ? .incompatible : .applicable,
                              detail: "\(patches.count) parche(s) en \(path) @ \(tag)",
                              patchCount: patches.count,
                              checkedAt: Date())
        } catch {
            return GroupCheck(groupID: group.id, state: .incompatible,
                              detail: "No se pudo leer \(path): \(error.localizedDescription)",
                              checkedAt: Date())
        }
    }

    static func checkAll(release: ProtonRelease, groups: [PatchGroup] = PatchRules.all,
                         machine: MachineProfile, force: Bool = false) -> [PatchGroupID: GroupCheck] {
        var out: [PatchGroupID: GroupCheck] = [:]
        for g in groups {
            // Valve no publica el árbol de parches de GE; esos grupos no aplican a sus tags.
            if release.family == .valve && !g.isBuiltIn {
                out[g.id] = GroupCheck(groupID: g.id, state: .incompatible,
                                       detail: "Los parches GE-Proton no existen en tags de Valve.",
                                       checkedAt: Date())
            } else {
                out[g.id] = check(group: g, tag: release.tag, machine: machine, force: force)
            }
        }
        return out
    }

    // MARK: - Aplicación local

    /// Aplica los parches de los grupos seleccionados a un árbol de Wine ya clonado.
    /// Registra los parches fallidos para impedir compilar un runtime incompleto.
    static func applyGroups(repoRoot: String, wineRoot: String, groups: [PatchGroup],
                            patchBinary: String, log: @escaping (String) -> Void) -> PatchApplyResult {
        var result = PatchApplyResult()

        // Primero el script de preparación de GE-Proton, si existe.
        let prep = repoRoot + "/" + PatchRules.protonPrepScript
        if FileManager.default.fileExists(atPath: prep) {
            log("Preparando árbol Wine con protonprep-valve-staging.sh…")
            makeExecutable(prep)
            let r = shellRun("/bin/bash", args: [prep], cwd: wineRoot) { log($0) }
            log(r.ok ? "  Preparación OK" : "  Preparación con avisos (código \(r.code))")
            if !r.ok {
                result.failed.append("protonprep-valve-staging.sh")
                return result
            }
        }

        for group in groups {
            guard let rel = group.repoPath else { continue }
            let dir = repoRoot + "/" + rel
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir))?
                .filter { $0.hasSuffix(".patch") }.sorted() ?? []
            log("Grupo \(group.id.rawValue): \(names.count) parche(s)")
            for name in names {
                let file = dir + "/" + name
                let r = shellRun(patchBinary, args: ["-p1", "--forward", "--batch", "-i", file],
                                 cwd: wineRoot) { log($0) }
                let combined = r.combined.lowercased()
                if r.ok {
                    result.applied.append("\(group.id.rawValue)/\(name)")
                } else if combined.contains("previously applied") || combined.contains("reversed") {
                    result.skipped.append("\(group.id.rawValue)/\(name)")
                } else {
                    result.failed.append("\(group.id.rawValue)/\(name)")
                }
            }
        }
        return result
    }
}
