import Foundation

/// Qui parla amb qui: connexions TCP establertes del sistema amb el procés
/// que les té obertes.
///
/// macOS no permet interceptar per aplicació sense el permís Network
/// Extension d'Apple, però sí saber quina app ha obert cada connexió i,
/// si cal, tallar-la (bloquejar la IP remota o matar el procés).
public struct ConnectionInfo: Sendable {
    public let pid: Int32
    public let process: String
    public let path: String
    public let remote: String
    public let port: Int

    /// Nom de l'aplicació (.app) que hi ha darrere del procés; si no és cap
    /// app empaquetada, el nom del procés.
    public var app: String {
        guard let r = path.range(of: ".app/") else { return process }
        let head = path[path.startIndex..<r.lowerBound]
        return (String(head) as NSString).lastPathComponent
    }

    public var json: [String: Any] {
        ["pid": Int(pid), "process": process, "path": path, "app": app,
         "remote": remote, "port": port]
    }
}

public enum Connections {
    private static let lock = NSLock()
    private static var cache: (at: Date, items: [ConnectionInfo])?
    private static let cacheSeconds: TimeInterval = 2

    public static func snapshot(force: Bool = false) -> [ConnectionInfo] {
        lock.lock()
        if !force, let c = cache, Date().timeIntervalSince(c.at) < cacheSeconds {
            lock.unlock()
            return c.items
        }
        lock.unlock()

        let items = collect()
        lock.lock(); cache = (Date(), items); lock.unlock()
        return items
    }

    private static func collect() -> [ConnectionInfo] {
        let out = PF.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:ESTABLISHED", "-F", "pcn"]).output
        var result: [ConnectionInfo] = []
        var seen = Set<String>()
        var pid: Int32 = 0
        var command = ""

        for raw in out.split(separator: "\n") {
            let line = String(raw)
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p": pid = Int32(value) ?? 0; command = ""
            case "c": command = value
            case "n":
                guard pid > 0, let arrow = value.range(of: "->") else { continue }
                let remotePart = String(value[arrow.upperBound...])
                guard let ep = parseEndpoint(remotePart) else { continue }
                let key = "\(pid)|\(ep.host)|\(ep.port)"
                if seen.contains(key) { continue }
                seen.insert(key)
                result.append(ConnectionInfo(pid: pid, process: command,
                                             path: path(for: pid),
                                             remote: ep.host, port: ep.port))
            default: break
            }
        }
        return result.sorted { ($0.process, $0.remote) < ($1.process, $1.remote) }
    }

    static func parseEndpoint(_ s: String) -> (host: String, port: Int)? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        if t.hasPrefix("[") {
            guard let close = t.firstIndex(of: "]") else { return nil }
            let host = String(t[t.index(after: t.startIndex)..<close])
            let after = t.index(after: close)
            let portPart = t[after...].drop { $0 == ":" }
            return (host, Int(portPart) ?? 0)
        }
        guard let colon = t.lastIndex(of: ":") else { return nil }
        return (String(t[..<colon]), Int(t[t.index(after: colon)...]) ?? 0)
    }

    public static func isLoopback(_ host: String) -> Bool {
        host == "127.0.0.1" || host == "::1" || host.hasPrefix("127.")
    }

    static func path(for pid: Int32) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : ""
    }
}
