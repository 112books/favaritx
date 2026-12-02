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

    /// El proxy ha d'anar PRIMER. Si darrere hi ha els originals (reserva),
    /// macOS només els faria servir si el proxy no contesta.
    public static func pointsToLocal(_ servers: [String]) -> Bool {
        servers.first == localServer
    }

    /// Quins servidors ha de tenir un servei.
    ///
    /// - keepFallback cert: el proxy al davant i els originals darrere. Els
    ///   originals són els que ja hi havia darrere; si no n'hi ha cap (una
    ///   instal·lació anterior els va treure), es recuperen de la còpia.
    /// - keepFallback fals: només el proxy. És el mode privat, i és el que
    ///   evita que macOS faci servir un 8.8.8.8 de darrere per al seu propi
    ///   DNS xifrat, saltant-se el filtre.
    public static func serversToSet(current: [String], original: [String], keepFallback: Bool) -> [String] {
        guard keepFallback else { return [localServer] }
        let behind = current.filter { $0 != localServer }
        let rest = behind.isEmpty ? original.filter { $0 != localServer } : behind
        return [localServer] + rest
    }

    /// Posa 127.0.0.1 al davant dels servidors de cada servei actiu, amb els
    /// originals darrere si `keepFallback`.
    @discardableResult
    public static func enforce(paths: FavaritxPaths, keepFallback: Bool = false) -> Int {
        let backup = keepFallback ? loadBackup(paths) : nil
        var changed = 0
        for s in activeServices() {
            let cur = servers(for: s)
            let want = serversToSet(current: cur, original: backup?.servers[s] ?? [],
                                    keepFallback: keepFallback)
            guard cur != want else { continue }
            if setServers(want, for: s) { changed += 1 }
        }
        return changed
    }

    public static var isPointingToLocal: Bool {
        let services = activeServices()
        guard !services.isEmpty else { return false }
        return services.allSatisfy { pointsToLocal(servers(for: $0)) }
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
