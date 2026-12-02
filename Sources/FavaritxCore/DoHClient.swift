import Foundation

/// Minimal RFC 8484 DNS-over-HTTPS client.
public final class DoHClient: @unchecked Sendable {
    private var endpoints: [URL]
    private let session: URLSession
    private let lock = NSLock()
    private var _lastError: String?

    /// Últim error del DoH. S'escriu a cada consulta fallida i es llegeix des
    /// del vigilant de salut, en paral·lel: va sota el mateix lock que la resta
    /// (abans era una propietat mutable sense protecció).
    public var lastError: String? {
        lock.lock(); defer { lock.unlock() }
        return _lastError
    }

    private func setLastError(_ value: String?) {
        lock.lock(); _lastError = value; lock.unlock()
    }

    /// Adreces dels servidors DoH coneguts. Serveixen de reserva quan no les
    /// podem resoldre pel sistema (per exemple si ja ens hi hem apuntat).
    public static let knownIPs: [String: [String]] = [
        "dns.quad9.net": ["9.9.9.9", "149.112.112.112", "2620:fe::fe", "2620:fe::9"],
        "cloudflare-dns.com": ["1.1.1.1", "1.0.0.1", "2606:4700:4700::1111", "2606:4700:4700::1001"],
        "dns.mullvad.net": ["194.242.2.2", "2a07:e340::2"],
        "dns.adguard-dns.com": ["94.140.14.14", "94.140.15.15",
                                "2a10:50c0::ad1:ff", "2a10:50c0::ad2:ff"],
    ]

    /// host -> adreces que ja hem resolt pel sistema.
    private var resolved: [String: [String]] = [:]

    public init(endpoints: [URL]) {
        self.endpoints = endpoints
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 10
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
    }

    public func setEndpoints(_ urls: [URL]) {
        lock.lock(); endpoints = urls; lock.unlock()
    }

    // MARK: bootstrap

    /// El DNS del sistema acaba apuntant a nosaltres: si algu pregunta pel
    /// nostre propi servidor DoH, no podem comptar amb el sistema per
    /// resoldre'l, perque aniria a parar a nosaltres mateixos i seria un bucle
    /// que deixa el Mac sense resoldre res.
    ///
    /// Per aixo resolem els hosts dels endpoints ARA (abans de robar el DNS)
    /// i els guardem; despres el Resolver els respon ell mateix.
    public func bootstrap() {
        let eps: [URL] = lock.withLock { endpoints }
        for url in eps {
            guard let host = url.host?.lowercased(), !host.isEmpty else { continue }
            if lock.withLock({ resolved[host] != nil }) { continue }
            guard let addrs = DoHClient.lookup(host) else { continue }
            lock.lock(); resolved[host] = addrs; lock.unlock()
        }
    }

    /// Cert si el nom es el host d'algun dels nostres endpoints.
    public func isOwnEndpoint(_ name: String) -> Bool {
        let n = name.lowercased()
        let eps: [URL] = lock.withLock { endpoints }
        return eps.contains { $0.host?.lowercased() == n }
    }

    /// Adreces conegudes d'un host del DoH (les resoltes o, si no, les fixes).
    public func addresses(forHost name: String) -> [String] {
        let n = name.lowercased()
        if let a = lock.withLock({ resolved[n] }) { return a }
        return DoHClient.knownIPs[n] ?? []
    }

    /// getaddrinfo amb reserva a la taula fixa si el sistema no respon.
    static func lookup(_ host: String) -> [String]? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else {
            return knownIPs[host]
        }
        defer { freeaddrinfo(res) }
        var out: [String] = []
        var ptr: UnsafeMutablePointer<addrinfo>? = first
        while let cur = ptr {
            let ai = cur.pointee
            ptr = ai.ai_next
            var buf = [CChar](repeating: 0, count: 1025)
            if getnameinfo(ai.ai_addr, ai.ai_addrlen, &buf, socklen_t(buf.count),
                           nil, 0, NI_NUMERICHOST) == 0 {
                let s = String(cString: buf)
                if !out.contains(s) { out.append(s) }
            }
        }
        return out.isEmpty ? knownIPs[host] : out
    }

    public func query(_ message: [UInt8]) async throws -> [UInt8] {
        let eps: [URL] = lock.withLock { endpoints }
        var lastErr: Error = DoHError.noEndpoint
        for url in eps {
            do {
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue("application/dns-message", forHTTPHeaderField: "Content-Type")
                req.setValue("application/dns-message", forHTTPHeaderField: "Accept")
                req.httpBody = Data(message)
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                    throw DoHError.badStatus((resp as? HTTPURLResponse)?.statusCode ?? -1)
                }
                guard data.count >= 12 else { throw DoHError.empty }
                setLastError(nil)
                return [UInt8](data)
            } catch {
                lastErr = error
                setLastError("\(url.host ?? "?"): \(error.localizedDescription)")
            }
        }
        throw lastErr
    }
}

public enum DoHError: Error, CustomStringConvertible {
    case noEndpoint
    case badStatus(Int)
    case empty

    public var description: String {
        switch self {
        case .noEndpoint: return "cap servidor DoH configurat"
        case .badStatus(let s): return "HTTP \(s)"
        case .empty: return "resposta buida"
        }
    }
}
