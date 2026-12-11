import Foundation

final class VersionCatalog {

    static let shared = VersionCatalog()

    private let fallback: [ProtonRelease] = [
        ProtonRelease(tag: "GE-Proton11-14", family: .ge, title: "GE-Proton11-14",
                      publishedAt: nil, tarballURL: nil, checksumURL: nil, sizeBytes: nil),
        ProtonRelease(tag: "GE-Proton11-13", family: .ge, title: "GE-Proton11-13",
                      publishedAt: nil, tarballURL: nil, checksumURL: nil, sizeBytes: nil),
        ProtonRelease(tag: "GE-Proton11-12", family: .ge, title: "GE-Proton11-12",
                      publishedAt: nil, tarballURL: nil, checksumURL: nil, sizeBytes: nil),
        ProtonRelease(tag: "proton-11.0-3", family: .valve, title: "Proton 11.0-3",
                      publishedAt: nil, tarballURL: nil, checksumURL: nil, sizeBytes: nil)
    ]

    /// (major, secuencia) del tag: GE-Proton11-14 → (11, 14), proton-11.0-3 → (11, 3).
    private static func versionTuple(_ tag: String) -> (Int, Int) {
        let parts = tag.split(separator: "-")
        var major = 0
        for part in parts {
            guard let start = part.firstIndex(where: { $0.isNumber }) else { continue }
            let digits = part[start...].prefix(while: { $0.isNumber })
            if let n = Int(digits) { major = n; break }
        }
        let seq = parts.last.flatMap { Int(String($0)) } ?? 0
        return (major, seq)
    }

    func load(force: Bool = false) -> ([ProtonRelease], String?) {
        var found: Set<ProtonRelease> = []
        var warning: String?

        do {
            let data = try HTTPCache.shared.data(
                url: "https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases?per_page=30",
                cacheKey: "ge-releases", ttl: 1800, force: force)
            guard let items = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                throw HTTPFailure.badStatus(-2, "GE releases")
            }
            for item in items {
                guard let tag = item["tag_name"] as? String else { continue }
                let assets = (item["assets"] as? [[String: Any]]) ?? []
                func isX64(_ a: [String: Any], _ suffix: String) -> Bool {
                    let n = (a["name"] as? String ?? "").lowercased()
                    return n.hasSuffix(suffix) && !n.contains("aarch64") && !n.contains("arm64")
                }
                let x64 = assets.first { isX64($0, "-x86_64.tar.gz") }
                    ?? assets.first { isX64($0, ".tar.gz") }
                let sha = assets.first { isX64($0, "-x86_64.sha512sum") }
                    ?? assets.first { isX64($0, ".sha512sum") }
                found.insert(ProtonRelease(
                    tag: tag,
                    family: .ge,
                    title: item["name"] as? String ?? tag,
                    publishedAt: isoDate(item["published_at"] as? String),
                    tarballURL: x64?["browser_download_url"] as? String,
                    checksumURL: sha?["browser_download_url"] as? String,
                    sizeBytes: (x64?["size"] as? NSNumber)?.int64Value
                ))
            }
        } catch {
            warning = "No se pudieron descargar los releases de GE-Proton: \(error.localizedDescription)"
        }

        do {
            let data = try HTTPCache.shared.data(
                url: "https://api.github.com/repos/ValveSoftware/Proton/tags?per_page=30",
                cacheKey: "valve-tags", ttl: 3600, force: force)
            guard let items = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                throw HTTPFailure.badStatus(-2, "Valve tags")
            }
            for item in items {
                guard let tag = item["name"] as? String,
                      tag.hasPrefix("proton-") || tag == "experimental" else { continue }
                found.insert(ProtonRelease(tag: tag, family: .valve, title: tag,
                                           publishedAt: nil, tarballURL: nil,
                                           checksumURL: nil, sizeBytes: nil))
            }
        } catch {
            let w = "No se pudieron leer las etiquetas de Valve: \(error.localizedDescription)"
            warning = warning.map { $0 + "\n" + w } ?? w
        }

        if found.isEmpty {
            found = Set(fallback)
            if warning == nil { warning = "Sin conexión: se muestra la lista incluida." }
        }
        return (found.sorted { a, b in
            if a.family != b.family { return a.family == .ge }
            let ta = VersionCatalog.versionTuple(a.tag), tb = VersionCatalog.versionTuple(b.tag)
            if ta.0 != tb.0 { return ta.0 > tb.0 }
            if ta.1 != tb.1 { return ta.1 > tb.1 }
            return a.tag > b.tag
        }, warning)
    }
}
