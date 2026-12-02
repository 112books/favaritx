import Foundation

/// Configura el resolutor del sistema cap al proxy local.
///
/// A macOS, les regles rdr de pf no intercepten el transit que genera el
/// mateix equip (nomes el que travessa la interficie), aixi que la manera
/// fiable de fer que totes les consultes passin pel filtre es dir-li al
/// sistema que el seu servidor DNS es 127.0.0.1.
public enum DNSConfig {
    public static let localServer = "127.0.0.1"

    public struct Backup: Codable {
        public var servers: [String: [String]]
        public var at: Date
    }

    public static func activeServices() -> [String] {
        let out = PF.run("/usr/sbin/networksetup", ["-listallnetworkservices"]).output
        return out
            .split(separator: "\n")
            .dropFirst()
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("*") }
    }

    public static func servers(for service: String) -> [String] {
        let out = PF.run("/usr/sbin/networksetup", ["-getdnsservers", service]).output
        if out.lowercased().contains("aren't any") { return [] }
        return out.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    @discardableResult
    public static func setServers(_ servers: [String], for service: String) -> Bool {
        if servers.isEmpty {
            return PF.run("/usr/sbin/networksetup", ["-setdnsservers", service, "Empty"]).ok
        }
        return PF.run("/usr/sbin/networksetup", ["-setdnsservers", service] + servers).ok
    }

    public static func backupPath(_ paths: FavaritxPaths) -> URL {
        paths.home.appendingPathComponent("dns-backup.json")
    }

    /// Desa els servidors originals només la primera vegada. Si es tornés a
    /// desar a cada arrencada, la còpia ja contindria 127.0.0.1 i
    /// --restore-dns deixaria el sistema apuntant a un proxy mort.
    public static func saveBackup(_ paths: FavaritxPaths) {
        if loadBackup(paths) != nil { return }
        var current: [String: [String]] = [:]
        for s in activeServices() { current[s] = servers(for: s).filter { $0 != localServer } }
        let b = Backup(servers: current, at: Date())
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(b) {
            try? data.write(to: backupPath(paths), options: .atomic)
        }
    }

    public static func loadBackup(_ paths: FavaritxPaths) -> Backup? {
        guard let data = try? Data(contentsOf: backupPath(paths)) else { return nil }
        return try? JSONDecoder().decode(Backup.self, from: data)
    }

    /// Posa 127.0.0.1 al davant dels servidors de cada servei actiu.
    /// Deixem els originals darrere com a reserva si el proxy cau.
    /// Posa el proxy local com a unic resolutor (o amb els originals de reserva).
    ///
    /// Per defecte NO es deixa cap servidor darrere: si hi hagues un 8.8.8.8,
    /// macOS el fa servir per fer el seu propi DNS xifrat i se salta el filtre.
    @discardableResult
    public static func enforce(keepFallback: Bool = false) -> Int {
        var changed = 0
        for s in activeServices() {
            let cur = servers(for: s)
            if keepFallback {
                if cur.first == localServer { continue }
                let rest = cur.filter { $0 != localServer }
                if setServers([localServer] + rest, for: s) { changed += 1 }
            } else {
                if cur == [localServer] { continue }
                if setServers([localServer], for: s) { changed += 1 }
            }
        }
        return changed
    }

    public static var isPointingToLocal: Bool {
        let services = activeServices()
        guard !services.isEmpty else { return false }
        return services.allSatisfy { servers(for: $0) == [localServer] }
    }

    /// Torna als servidors originals. Els serveis que no surten a la còpia
    /// (o si no n'hi ha) es netegen de 127.0.0.1 perquè mai quedin
    /// apuntant a un proxy aturat.
    @discardableResult
    public static func restore(_ paths: FavaritxPaths) -> Int {
        var n = 0
        var done: Set<String> = []
        if let b = loadBackup(paths) {
            let active = Set(activeServices())
            for (service, original) in b.servers where active.contains(service) {
                if setServers(original.filter { $0 != localServer }, for: service) { n += 1 }
                done.insert(service)
            }
            try? FileManager.default.removeItem(at: backupPath(paths))
        }
        for s in activeServices() where !done.contains(s) {
            let cur = servers(for: s)
            guard cur.contains(localServer) else { continue }
            if setServers(cur.filter { $0 != localServer }, for: s) { n += 1 }
        }
        return n
    }
}
