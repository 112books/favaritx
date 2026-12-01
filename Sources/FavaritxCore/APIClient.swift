import Foundation

/// Client used by the menu bar app to talk to the daemon on 127.0.0.1.
public final class APIClient: @unchecked Sendable {
    private let base: URL
    private let token: String
    private let session: URLSession

    public init(port: UInt16, token: String) {
        self.base = URL(string: "http://127.0.0.1:\(port)")!
        self.token = token
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.connectionProxyDictionary = [:]
        self.session = URLSession(configuration: cfg)
    }

    public struct Status: Sendable {
        public var enabled = false
        public var port: UInt16 = 53
        public var upstream = ""
        public var rules = 0
        public var cacheEntries = 0
        public var counters: [String: Int] = [:]
        public var lists: [(name: String, count: Int)] = []
        public var pfHooked = false
        public var lastError: String?
        public var reachable = false
    }

    public func status() async -> Status? {
        guard let obj = await get("/api/status") else { return nil }
        var s = Status()
        s.reachable = true
        s.enabled = obj["enabled"] as? Bool ?? false
        s.port = UInt16(obj["port"] as? Int ?? 53)
        s.upstream = obj["upstream"] as? String ?? ""
        s.rules = obj["rules"] as? Int ?? 0
        s.cacheEntries = obj["cacheEntries"] as? Int ?? 0
        s.counters = (obj["counters"] as? [String: Int]) ?? [:]
        s.pfHooked = obj["pfHooked"] as? Bool ?? false
        s.lastError = obj["lastError"] as? String
        if let lists = obj["lists"] as? [[String: Any]] {
            s.lists = lists.compactMap { d in
                guard let n = d["name"] as? String else { return nil }
                return (n, d["count"] as? Int ?? 0)
            }
        }
        return s
    }

    public struct Entry: Identifiable, Sendable {
        public let id: Int
        public let at: Date
        public let domain: String
        public let qtype: String
        public let outcome: String
        public let client: String
    }

    public func recentQueries(limit: Int = 150, outcome: String? = nil) async -> [Entry] {
        var path = "/api/log?limit=\(limit)"
        if let o = outcome { path += "&outcome=\(o)" }
        guard let obj = await get(path), let arr = obj["entries"] as? [[String: Any]] else { return [] }
        return arr.compactMap { d in
            guard let seq = d["seq"] as? Int, let dom = d["domain"] as? String else { return nil }
            let ts = d["at"] as? Int ?? 0
            return Entry(id: seq, at: Date(timeIntervalSince1970: TimeInterval(ts)),
                         domain: dom, qtype: d["qtype"] as? String ?? "?",
                         outcome: d["outcome"] as? String ?? "?",
                         client: d["client"] as? String ?? "")
        }
    }

    @discardableResult
    public func setEnabled(_ on: Bool) async -> Bool {
        (await post("/api/enabled", ["value": on])) != nil
    }

    @discardableResult
    public func reloadLists() async -> Bool {
        (await post("/api/lists/reload", [:])) != nil
    }

    @discardableResult
    public func updateLists() async -> Bool {
        (await post("/api/lists/update", [:])) != nil
    }

    @discardableResult
    public func allow(_ domain: String) async -> Bool {
        (await post("/api/allow", ["domain": domain])) != nil
    }

    @discardableResult
    public func flushCache() async -> Bool {
        (await post("/api/cache/flush", [:])) != nil
    }

    // MARK: transport

    private func request(_ method: String, _ path: String, _ body: [String: Any]?) -> URLRequest {
        var req = URLRequest(url: URL(string: path, relativeTo: base)!)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let b = body {
            req.httpBody = try? JSONSerialization.data(withJSONObject: b)
        }
        return req
    }

    private func get(_ path: String) async -> [String: Any]? {
        do {
            let (data, resp) = try await session.data(for: request("GET", path, nil))
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        } catch { return nil }
    }

    private func post(_ path: String, _ body: [String: Any]) async -> [String: Any]? {
        do {
            let (data, resp) = try await session.data(for: request("POST", path, body))
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        } catch { return nil }
    }
}
