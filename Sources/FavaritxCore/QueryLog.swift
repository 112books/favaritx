import Foundation

public struct LogEntry: Sendable {
    public let seq: Int
    public let at: Date
    public let domain: String
    public let qtype: UInt16
    /// "blocked" | "would_block" | "forwarded" | "cached" | "error"
    public let outcome: String
    public let client: String
    /// Primera vegada que veiem aquest domini des que el motor va arrencar.
    public let isNew: Bool

    public var json: [String: Any] {
        ["seq": seq,
         "at": Int(at.timeIntervalSince1970),
         "domain": domain,
         "qtype": qtypeName(qtype),
         "outcome": outcome,
         "client": client,
         "new": isNew]
    }

    public var qtypeName_: String { qtypeName(qtype) }
}

/// Nom del tipus, sempre per la mateixa taula que fa servir la llegenda del
/// panell (`RecordType`), perquè no hi hagi dues llistes que divergeixin.
public func qtypeName(_ t: UInt16) -> String { RecordType.name(t) }

public final class QueryLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [LogEntry] = []
    private var seq = 0
    private let capacity: Int

    public private(set) var blockedCount = 0
    public private(set) var forwardedCount = 0
    public private(set) var cachedCount = 0
    public private(set) var errorCount = 0
    public private(set) var wouldBlockCount = 0

    /// Dominis vistos des de l'arrencada (per marcar els nous a la llista).
    private var seen: Set<String> = []

    public init(capacity: Int = 3000) { self.capacity = capacity }

    public func add(domain: String, qtype: UInt16, outcome: String, client: String) {
        lock.lock()
        seq += 1
        let isNew = !seen.contains(domain)
        seen.insert(domain)
        if seen.count > 50_000 { seen.removeAll(keepingCapacity: true) }
        entries.append(LogEntry(seq: seq, at: Date(), domain: domain, qtype: qtype,
                                outcome: outcome, client: client, isNew: isNew))
        switch outcome {
        case "blocked": blockedCount += 1
        case "would_block": wouldBlockCount += 1
        case "forwarded": forwardedCount += 1
        case "cached": cachedCount += 1
        default: errorCount += 1
        }
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        lock.unlock()
    }

    public func recent(limit: Int, outcome: String? = nil) -> [LogEntry] {
        lock.lock(); defer { lock.unlock() }
        let filtered = outcome.map { o in entries.filter { $0.outcome == o } } ?? entries
        return Array(filtered.suffix(max(0, limit))).reversed()
    }

    public func counters() -> [String: Int] {
        lock.lock(); defer { lock.unlock() }
        return ["blocked": blockedCount, "would_block": wouldBlockCount,
                "forwarded": forwardedCount, "cached": cachedCount, "errors": errorCount]
    }

    public func resetCounters() {
        lock.lock()
        blockedCount = 0; wouldBlockCount = 0; forwardedCount = 0; cachedCount = 0; errorCount = 0
        lock.unlock()
    }
}
