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
    private var _mode: DNSMode

    public init(blocklist: Blocklist, cache: DNSCache, doh: DoHClient,
                log: QueryLog, enabled: Bool, mode: DNSMode = .enforcing) {
        self.blocklist = blocklist
        self.cache = cache
        self.doh = doh
        self.log = log
        self._enabled = enabled
        self._mode = mode
    }

    /// Enforcing bloqueja; monitor només ho apunta.
    public var mode: DNSMode {
        get { lock.lock(); defer { lock.unlock() }; return _mode }
        set { lock.lock(); _mode = newValue; lock.unlock() }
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

        // El nostre propi servidor DoH: contestem nosaltres amb les adreces que
        // vam resoldre a l'arrencada. Si el DNS del sistema apunta a nosaltres i
        // nosaltres preguntéssim al sistema per resoldre'l, seria un bucle que
        // deixaria el Mac sense xarxa (ni tan sols podríem fer DoH).
        if doh.isOwnEndpoint(q.name) {
            let all = doh.addresses(forHost: q.name)
            let v4 = all.filter { !$0.contains(":") }
            let v6 = all.filter { $0.contains(":") }
            switch q.qtype {
            case 1 where !v4.isEmpty, 28 where !v6.isEmpty:
                let resp = DNSWire.addressResponse(query: query, questionEnd: q.endOffset,
                                                   ipv4: q.qtype == 1 ? v4 : [],
                                                   ipv6: q.qtype == 28 ? v6 : [])
                log.add(domain: q.name, qtype: q.qtype, outcome: "cached", client: client)
                return resp
            case 1, 28:
                // el coneixem, però no tenim adreces d'aquesta família
                log.add(domain: q.name, qtype: q.qtype, outcome: "cached", client: client)
                return DNSWire.errorResponse(query: query, questionEnd: q.endOffset, rcode: 0)
            default:
                // MAIL, HTTPS...: no els resolem nosaltres i no podem delegar
                return DNSWire.servfail(query: query)
            }
        }

        let blocked = blocklist.isBlocked(q.name)
        switch BlockDecision.decide(enabled: enabled, mode: mode, blocked: blocked) {
        case .block:
            log.add(domain: q.name, qtype: q.qtype, outcome: "blocked", client: client)
            return DNSWire.errorResponse(query: query, questionEnd: q.endOffset, rcode: 3)
        case .observe:
            // mode monitor: ho apuntem i el deixem passar com si res
            log.add(domain: q.name, qtype: q.qtype, outcome: "would_block", client: client)
        case .forward:
            break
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
