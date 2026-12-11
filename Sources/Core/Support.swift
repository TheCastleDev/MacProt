import Foundation

// MARK: - Procesos

struct ShellResult {
    let code: Int32
    let stdout: String
    let stderr: String
    var ok: Bool { code == 0 }
    var combined: String { stdout + stderr }
}

enum ShellFailure: Error, LocalizedError {
    case missingExecutable(String)
    case failed(String, ShellResult)

    var errorDescription: String? {
        switch self {
        case .missingExecutable(let p): return "No se encuentra el ejecutable: \(p)"
        case .failed(let cmd, let r):
            return "Falló «\(cmd)» (código \(r.code)):\n\(r.stderr.isEmpty ? r.stdout : r.stderr)"
        }
    }
}

/// Ejecuta un comando y llama a `line` por cada fragmento que sale (para el log de la UI).
func shellRun(_ executable: String,
              args: [String],
              cwd: String? = nil,
              env: [String: String]? = nil,
              line: ((String) -> Void)? = nil) -> ShellResult {
    guard FileManager.default.isExecutableFile(atPath: executable) || !executable.contains("/") else {
        return ShellResult(code: 127, stdout: "", stderr: "No ejecutable: \(executable)")
    }

    let p = Process()
    p.executableURL = URL(fileURLWithPath: executable)
    p.arguments = args
    if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
    var environment = ProcessInfo.processInfo.environment
    // Un build no debe abrir diálogos de credenciales: si falla, que falle rápido y con log.
    environment["GIT_TERMINAL_PROMPT"] = "0"
    environment["GIT_ASKPASS"] = "/usr/bin/true"
    if let env {
        for (k, v) in env { environment[k] = v }
    }
    p.environment = environment

    let out = Pipe()
    let err = Pipe()
    p.standardOutput = out
    p.standardError = err

    var outText = ""
    var errText = ""
    let lock = NSLock()

    func attach(_ pipe: Pipe, isErr: Bool) {
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            guard let s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return }
            lock.lock()
            if isErr { errText += s } else { outText += s }
            lock.unlock()
            if let line {
                s.split(separator: "\n", omittingEmptySubsequences: true).forEach { line(String($0)) }
            }
        }
    }
    attach(out, isErr: false)
    attach(err, isErr: true)

    do {
        try p.run()
    } catch {
        return ShellResult(code: 127, stdout: "", stderr: "\(error)")
    }
    p.waitUntilExit()
    for pipe in [out, err] {
        if let data = try? pipe.fileHandleForReading.readToEnd(),
           let s = String(data: data, encoding: .utf8) {
            lock.lock()
            if pipe === out { outText += s } else { errText += s }
            lock.unlock()
            line?(s)
        }
        pipe.fileHandleForReading.readabilityHandler = nil
    }
    return ShellResult(code: p.terminationStatus, stdout: outText, stderr: errText)
}

func resolve(_ name: String, preferred: String? = nil) -> String? {
    if let preferred, FileManager.default.isExecutableFile(atPath: preferred) { return preferred }
    if name.contains("/") { return FileManager.default.isExecutableFile(atPath: name) ? name : nil }
    let r = shellRun("/usr/bin/which", args: [name])
    guard r.ok else { return nil }
    let p = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    return p.isEmpty ? nil : p
}

// MARK: - Red con caché en disco

enum HTTPFailure: Error, LocalizedError {
    case badStatus(Int, String)
    var errorDescription: String? {
        switch self { case .badStatus(let c, let u): return "HTTP \(c) al descargar \(u)" }
    }
}

final class HTTPCache {
    static let shared = HTTPCache()
    private let root: String

    init() {
        let dir = "\(NSHomeDirectory())/Library/Application Support/MacProt/Cache"
        root = dir
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }

    private func path(for key: String) -> String {
        root + "/" + key.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression) + ".cache"
    }

    func data(url: String, cacheKey: String? = nil, ttl: TimeInterval = 3600, force: Bool = false) throws -> Data {
        let key = cacheKey ?? url
        let p = path(for: key)
        if !force, let attrs = try? FileManager.default.attributesOfItem(atPath: p),
           let date = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(date) < ttl,
           let cached = try? Data(contentsOf: URL(fileURLWithPath: p)) {
            return cached
        }

        guard let u = URL(string: url) else { throw HTTPFailure.badStatus(-1, url) }
        var request = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 40)
        request.setValue("MacProt-Manager/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        let sem = DispatchSemaphore(value: 0)
        var result: Data?
        var error: Error?
        var status = 0
        URLSession.shared.dataTask(with: request) { d, response, e in
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            result = d
            error = e
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 45)

        if let error { throw error }
        guard status == 200, let data = result else { throw HTTPFailure.badStatus(status, url) }
        try? data.write(to: URL(fileURLWithPath: p), options: .atomic)
        return data
    }

    func clear() {
        try? FileManager.default.removeItem(atPath: root)
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }
}

// MARK: - Utilidades

func trimmedLines(_ text: String) -> [String] {
    text.replacingOccurrences(of: "\r\n", with: "\n")
        .split(separator: "\n", omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespaces) }
}

func writeText(_ text: String, to path: String) throws {
    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                             withIntermediateDirectories: true)
    try text.write(toFile: path, atomically: true, encoding: .utf8)
}

func readText(_ path: String) -> String? {
    try? String(contentsOfFile: path, encoding: .utf8)
}

func shQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

func makeExecutable(_ path: String) {
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
}

func isoDate(_ s: String?) -> Date? {
    guard let s else { return nil }
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
}
