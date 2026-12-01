import Foundation

public enum Outcome: String {
    case blocked, forwarded, cached, error
}

public final class Resolver: @unchecked Sendable {
    public let blocklist: Blocklist
    public let cache: DNSCache
    public let doh: DoHClient
    public let log: QueryLog

    private let lock = NSLock()
    private var _enabled: Bool

    public init(blocklist: Blocklist, cache: DNSCache, doh: DoHClient,
                log: QueryLog, enabled: Bool) {
        self.blocklist = blocklist
        self.cache = cache
        self.doh = doh
        self.log = log
        self._enabled = enabled
    }

    public var enabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _enabled }
        set { lock.lock(); _enabled = newValue; lock.unlock() }
    }

    /// Returns the DNS response to send back, or nil when the packet is not a
    /// query we handle (responses, malformed input).
    public func handle(query: [UInt8], client: String) async -> [UInt8]? {
        guard let msg = DNSWire.header(query) else { return nil }
        if DNSWire.qr(msg.flags) { return nil }           // not a query
        guard let q = msg.question else { return nil }
        let qid = msg.id

        if !enabled {
            do {
                let resp = try await doh.query(query)
                log.add(domain: q.name, qtype: q.qtype, outcome: "forwarded", client: client)
                return resp
            } catch {
                log.add(domain: q.name, qtype: q.qtype, outcome: "error", client: client)
                return DNSWire.servfail(query: query)
            }
        }

        if blocklist.isBlocked(q.name) {
            log.add(domain: q.name, qtype: q.qtype, outcome: "blocked", client: client)
            return DNSWire.errorResponse(query: query, questionEnd: q.endOffset, rcode: 3)
        }

        let key = DNSCache.key(q)
        if let hit = cache.get(key) {
            log.add(domain: q.name, qtype: q.qtype, outcome: "cached", client: client)
            return DNSWire.withID(hit, qid)
        }

        do {
            let resp = try await doh.query(query)
            let ttl = DNSWire.minTTL(resp) ?? 300
            cache.put(key, data: DNSWire.zeroedID(resp), ttl: ttl)
            log.add(domain: q.name, qtype: q.qtype, outcome: "forwarded", client: client)
            return DNSWire.withID(resp, qid)
        } catch {
            log.add(domain: q.name, qtype: q.qtype, outcome: "error", client: client)
            return DNSWire.servfail(query: query)
        }
    }
}
