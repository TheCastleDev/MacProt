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
    static func applyGroups(repoRoot: String, wineRoot: String, stagingRoot: String, groups: [PatchGroup],
                            patchBinary: String, gitBinary: String, log: @escaping (String) -> Void) -> PatchApplyResult {
        var result = PatchApplyResult()

        // El script completo de GE espera un checkout de Proton con submódulos
        // hermanos. MacProt compila Wine por separado, así que ejecuta la fase
        // de Wine-Staging con las opciones indicadas por el tag de GE.
        let prep = repoRoot + "/" + PatchRules.protonPrepScript
        if FileManager.default.fileExists(atPath: prep) {
            let staging = stagingRoot + "/staging/patchinstall.py"
            guard FileManager.default.fileExists(atPath: staging),
                  let script = try? String(contentsOfFile: prep, encoding: .utf8),
                  let start = script.range(of: "../wine-staging/staging/patchinstall.py") else {
                log("No se encontró la fase Wine-Staging de este tag de GE.")
                result.failed.append("Wine-Staging: preparación no disponible")
                return result
            }
            // Conserva los argumentos de la invocación multilínea de GE.
            let tail = script[start.upperBound...]
            let lines = tail.components(separatedBy: .newlines)
            var arguments = ""
            for line in lines {
                arguments += " " + line.replacingOccurrences(of: "\\", with: "")
                    .replacingOccurrences(of: "\"", with: "")
                if !line.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("\\") { break }
            }
            let options = arguments.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard options.contains("--all"), options.contains("--no-autoconf") else {
                log("La invocación de Wine-Staging cambió en este tag.")
                result.failed.append("Wine-Staging: argumentos desconocidos")
                return result
            }
            log("Preparando Wine-Staging con las opciones de GE-Proton…")
            let r = shellRun(staging, args: options, cwd: wineRoot) { log($0) }
            guard r.ok else {
                result.failed.append("Wine-Staging (código \(r.code))")
                return result
            }
            log("  Wine-Staging preparado")
        }

        for group in groups {
            guard let rel = group.repoPath else { continue }
            let dir = repoRoot + "/" + rel
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir))?
                .filter { $0.hasSuffix(".patch") }.sorted() ?? []
            log("Grupo \(group.id.rawValue): \(names.count) parche(s)")
            for name in names {
                let file = dir + "/" + name
                if group.id == .videoRework {
                    // La serie multimedia renombra archivos de winegstreamer
                    // a winedmo. Git aplica los renombrados y evita dejar
                    // medio parche escrito si un archivo no coincide.
                    let check = shellRun(gitBinary, args: ["-C", wineRoot, "apply", "--check", file])
                    if !check.ok {
                        let reverse = shellRun(gitBinary, args: ["-C", wineRoot, "apply", "--reverse", "--check", file])
                        if reverse.ok {
                            result.skipped.append("videoRework/" + name)
                            continue
                        }
                        log(check.combined)
                        result.failed.append("videoRework/" + name)
                        return result
                    }
                    let applied = shellRun(gitBinary, args: ["-C", wineRoot, "apply", file]) { log($0) }
                    guard applied.ok else {
                        result.failed.append("videoRework/" + name)
                        return result
                    }
                    result.applied.append("videoRework/" + name)
                    continue
                }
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
