import Foundation

public struct LogEntry: Sendable {
    public let seq: Int
    public let at: Date
    public let domain: String
    public let qtype: UInt16
    public let outcome: String   // "blocked" | "forwarded" | "cached" | "error"
    public let client: String

    public var json: [String: Any] {
        ["seq": seq,
         "at": Int(at.timeIntervalSince1970),
         "domain": domain,
         "qtype": qtypeName(qtype),
         "outcome": outcome,
         "client": client]
    }

    public var qtypeName_: String { qtypeName(qtype) }
}

public func qtypeName(_ t: UInt16) -> String {
    switch t {
    case 1: return "A"
    case 2: return "NS"
    case 5: return "CNAME"
    case 6: return "SOA"
    case 12: return "PTR"
    case 15: return "MX"
    case 16: return "TXT"
    case 28: return "AAAA"
    case 33: return "SRV"
    case 43: return "DS"
    case 48: return "DNSKEY"
    case 64: return "SVCB"
    case 65: return "HTTPS"
    case 255: return "ANY"
    default: return "T\(t)"
    }
}

public final class QueryLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [LogEntry] = []
    private var seq = 0
    private let capacity: Int

    public private(set) var blockedCount = 0
    public private(set) var forwardedCount = 0
    public private(set) var cachedCount = 0
    public private(set) var errorCount = 0

    public init(capacity: Int = 3000) { self.capacity = capacity }

    public func add(domain: String, qtype: UInt16, outcome: String, client: String) {
        lock.lock()
        seq += 1
        entries.append(LogEntry(seq: seq, at: Date(), domain: domain, qtype: qtype,
                                outcome: outcome, client: client))
        switch outcome {
        case "blocked": blockedCount += 1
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
        return ["blocked": blockedCount, "forwarded": forwardedCount,
                "cached": cachedCount, "errors": errorCount]
    }

    public func resetCounters() {
        lock.lock()
        blockedCount = 0; forwardedCount = 0; cachedCount = 0; errorCount = 0
        lock.unlock()
    }
}
