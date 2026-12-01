import Foundation

/// Domain blocklist with suffix matching, plus an allowlist of exceptions.
public final class Blocklist: @unchecked Sendable {
    private let lock = NSLock()
    private var blocked: Set<String> = []
    private var allowed: Set<String> = []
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
                  let text = try? String(contentsOf: f, encoding: .utf8) else { continue }
            var n = 0
            for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
                if let d = Blocklist.normalize(String(line)) {
                    acc.insert(d); n += 1
                }
            }
            counts[name] = n
        }

        let allow = Set(settings.allowlist.compactMap { Blocklist.normalize($0) })

        lock.lock()
        blocked = acc
        allowed = allow
        sourceCounts = counts
        loadedAt = Date()
        lock.unlock()
    }

    public func setAllowlist(_ domains: [String]) {
        let a = Set(domains.compactMap { Blocklist.normalize($0) })
        lock.lock(); allowed = a; lock.unlock()
    }

    /// true when `domain` (or any parent suffix) is on the blocklist and not allowlisted.
    public func isBlocked(_ domain: String) -> Bool {
        let d = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !d.isEmpty else { return false }
        lock.lock(); defer { lock.unlock() }
        if suffixMatch(d, in: allowed) { return false }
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
