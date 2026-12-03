import Foundation

/// Domain blocklist with suffix matching, plus an allowlist of exceptions.
public final class Blocklist: @unchecked Sendable {
    private let lock = NSLock()
    private var blocked: Set<String> = []
    private var allowed: Set<String> = []
    /// Dominis bloquejats per l'usuari des del panell (regles `block`).
    private var userBlocked: Set<String> = []
    private var loadedAt: Date = .distantPast
    private var sourceCounts: [String: Int] = [:]

    public init() {}

    public var rulesCount: Int {
        lock.lock(); defer { lock.unlock() }
        return blocked.count
    }

    public var stats: [String: Int] {
        lock.lock(); defer { lock.unlock() }
        return sourceCounts
    }

    public var lastLoaded: Date {
        lock.lock(); defer { lock.unlock() }
        return loadedAt
    }

    public func load(paths: FavaritxPaths, settings: Settings) {
        var acc: Set<String> = []
        var counts: [String: Int] = [:]
        let fm = FileManager.default

        for name in settings.enabledLists.sorted() {
            let f = paths.listsDir.appendingPathComponent("\(name).txt")
            guard fm.fileExists(atPath: f.path),
                  let data = try? Data(contentsOf: f, options: .mappedIfSafe) else { continue }
            counts[name] = Blocklist.parse(data, into: &acc)
        }

        let allow = Set(settings.allowlist.compactMap { Blocklist.normalize($0) })
        let userBlocks = Set(settings.blockRules.compactMap { Blocklist.normalize($0.domain) })

        lock.lock()
        blocked = acc
        allowed = allow
        userBlocked = userBlocks
        sourceCounts = counts
        loadedAt = Date()
        lock.unlock()
    }

    public func setAllowlist(_ domains: [String]) {
        let a = Set(domains.compactMap { Blocklist.normalize($0) })
        lock.lock(); allowed = a; lock.unlock()
    }

    /// Dominis que l'usuari ha bloquejat a mà, sense haver de recarregar les
    /// llistes senceres.
    public func setUserBlocks(_ domains: [String]) {
        let b = Set(domains.compactMap { Blocklist.normalize($0) })
        lock.lock(); userBlocked = b; lock.unlock()
    }

    /// true when `domain` (or any parent suffix) is on the blocklist and not allowlisted.
    public func isBlocked(_ domain: String) -> Bool {
        let d = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !d.isEmpty else { return false }
        lock.lock(); defer { lock.unlock() }
        if suffixMatch(d, in: allowed) { return false }
        if suffixMatch(d, in: userBlocked) { return true }
        return suffixMatch(d, in: blocked)
    }

    private func suffixMatch(_ d: String, in set: Set<String>) -> Bool {
        if set.isEmpty { return false }
        if set.contains(d) { return true }
        var parts = d.split(separator: ".")
        if parts.count < 2 { return false }
        while parts.count > 1 {
            parts.removeFirst()
            if set.contains(parts.joined(separator: ".")) { return true }
        }
        return false
    }

    /// Analitza una llista sencera treballant amb bytes (equivalent a aplicar
    /// `normalize` a cada línia, però sense crear un String per línia).
    /// Retorna quantes línies vàlides s'hi han trobat.
    public static func parse(_ data: Data, into set: inout Set<String>) -> Int {
        var n = 0
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let b = raw.bindMemory(to: UInt8.self)
            let count = b.count
            var tok = [UInt8](); tok.reserveCapacity(256)
            var i = 0
            while i < count {
                // límits de la línia
                var end = i
                while end < count && b[end] != 10 { end += 1 }
                let next = end + 1
                // treu comentari
                var lineEnd = i
                while lineEnd < end && b[lineEnd] != 35 { lineEnd += 1 }   // '#'
                // últim camp separat per espais o tabuladors
                var e = lineEnd
                while e > i && isSpace(b[e - 1]) { e -= 1 }
                var s = e
                while s > i && !isSpace(b[s - 1]) { s -= 1 }
                // primer caràcter no blanc, per descartar comentaris '!'
                var f = i
                while f < e && isSpace(b[f]) { f += 1 }
                if s < e && b[f] != 33 {                                   // '!'
                    tok.removeAll(keepingCapacity: true)
                    for k in s..<e { tok.append(b[k]) }
                    if let d = cleanToken(&tok) { set.insert(d); n += 1 }
                }
                i = next
            }
        }
        return n
    }

    @inline(__always) private static func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 13 }

    /// Mateixes regles que `normalize` sobre un sol camp.
    private static func cleanToken(_ t: inout [UInt8]) -> String? {
        var lo = 0, hi = t.count
        if hi - lo >= 2 && t[lo] == 124 && t[lo + 1] == 124 { lo += 2 }      // ||
        if hi - lo >= 1 && t[lo] == 124 { lo += 1 }                          // |
        if hi > lo && t[hi - 1] == 94 { hi -= 1 }                            // ^
        while hi - lo >= 2 && t[lo] == 42 && t[lo + 1] == 46 { lo += 2 }     // *.
        while hi > lo && t[lo] == 46 { lo += 1 }                             // .
        while hi > lo && t[hi - 1] == 46 { hi -= 1 }
        guard hi - lo >= 3 else { return nil }
        var dot = false
        for k in lo..<hi {
            var c = t[k]
            if c >= 65 && c <= 90 { c += 32; t[k] = c }                     // minúscules
            if c == 46 { dot = true; continue }
            let ok = (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 45 || c == 95
            if !ok { return nil }
        }
        guard dot else { return nil }
        return String(decoding: t[lo..<hi], as: UTF8.self)
    }

    /// Accepts hosts-file lines (`0.0.0.0 ads.example.com`), plain domains,
    /// adblock style (`||example.com^`) and `*.example.com`.
    public static func normalize(_ raw: String) -> String? {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        if line.hasPrefix("#") || line.hasPrefix("!") { return nil }
        if let hash = line.firstIndex(of: "#") { line = String(line[..<hash]) }
        line = line.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }
        if line.contains(" ") || line.contains("\t") {
            // hosts format: last field is the hostname
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { return nil }
            line = String(parts[parts.count - 1])
        }
        if line.hasPrefix("||") { line.removeFirst(2) }
        if line.hasPrefix("|") { line.removeFirst() }
        if line.hasSuffix("^") { line.removeLast() }
        while line.hasPrefix("*.") { line.removeFirst(2) }
        while line.hasPrefix(".") { line.removeFirst() }
        while line.hasSuffix(".") { line.removeLast() }
        let lower = line.lowercased()
        guard lower.count >= 3, lower.contains(".") else { return nil }
        guard !lower.contains("/") && !lower.contains(":") && !lower.contains(" ") else { return nil }
        let okChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-_")
        guard lower.unicodeScalars.allSatisfy({ okChars.contains($0) }) else { return nil }
        return lower
    }
}
