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
        public var killSwitch = false
        public var mode = "enforcing"
        public var vpn: [String] = []
        public var vpnServices: [String] = []
        public var activeProfile: String?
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
        s.killSwitch = obj["killSwitch"] as? Bool ?? false
        s.mode = obj["mode"] as? String ?? "enforcing"
        s.vpn = (obj["vpn"] as? [String]) ?? []
        s.vpnServices = (obj["vpnServices"] as? [String]) ?? []
        s.activeProfile = obj["activeProfile"] as? String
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
        /// Primera vegada que es veu aquest domini des de l'arrencada.
        public let isNew: Bool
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
                         client: d["client"] as? String ?? "",
                         isNew: d["new"] as? Bool ?? false)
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

    /// Regla amb procedencia: permetre o blocar un domini.
    @discardableResult
    public func rule(domain: String, action: String, note: String? = nil) async -> Bool {
        var body: [String: Any] = ["domain": domain, "action": action]
        if let note { body["note"] = note }
        return (await post("/api/rules", body)) != nil
    }

    @discardableResult
    public func removeRule(domain: String, action: String) async -> Bool {
        (await post("/api/rules/remove", ["domain": domain, "action": action])) != nil
    }

    @discardableResult
    public func setMode(_ mode: String) async -> Bool {
        (await post("/api/mode", ["mode": mode])) != nil
    }

    @discardableResult
    public func flushCache() async -> Bool {
        (await post("/api/cache/flush", [:])) != nil
    }

    // MARK: funcionalitats (connexions, perfils, mode estricte)

    public struct Conn: Identifiable, Sendable {
        public let id: String
        public let pid: Int
        public let process: String
        public let app: String
        public let remote: String
        public let port: Int
        /// Camí de l'executable, per treure'n la icona a la interficie.
        public let path: String
    }

    public struct BrowserStatus: Identifiable, Sendable {
        public var id: String { browser }
        public let browser: String
        public let mode: String
        public let detail: String
        public let bypassing: Bool
        public let running: Bool
        public let readable: Bool
    }

    public func connections() async -> [Conn] {
        guard let obj = await get("/api/connections"),
              let arr = obj["connections"] as? [[String: Any]] else { return [] }
        return arr.compactMap { d in
            guard let pid = d["pid"] as? Int, let proc = d["process"] as? String,
                  let remote = d["remote"] as? String else { return nil }
            let port = d["port"] as? Int ?? 0
            return Conn(id: "\(pid)|\(remote)|\(port)", pid: pid, process: proc,
                        app: d["app"] as? String ?? proc,
                        remote: remote, port: port,
                        path: d["path"] as? String ?? "")
        }
    }

    public func browsers() async -> [BrowserStatus] {
        guard let obj = await get("/api/browsers"),
              let arr = obj["browsers"] as? [[String: Any]] else { return [] }
        return arr.compactMap { d in
            guard let b = d["browser"] as? String else { return nil }
            return BrowserStatus(browser: b,
                                 mode: d["mode"] as? String ?? "?",
                                 detail: d["detail"] as? String ?? "",
                                 bypassing: d["bypassing"] as? Bool ?? false,
                                 running: d["running"] as? Bool ?? false,
                                 readable: d["readable"] as? Bool ?? true)
        }
    }

    @discardableResult public func block(_ ip: String) async -> Bool {
        (await post("/api/block", ["ip": ip])) != nil
    }

    @discardableResult public func unblock(_ ip: String) async -> Bool {
        (await post("/api/unblock", ["ip": ip])) != nil
    }

    @discardableResult public func kill(pid: Int) async -> Bool {
        (await post("/api/kill", ["pid": pid])) != nil
    }

    public func profiles() async -> (list: [(name: String, ssid: String?, kill: Bool)], active: String?, auto: Bool) {
        guard let obj = await get("/api/profiles") else { return ([], nil, false) }
        let arr = obj["profiles"] as? [[String: Any]] ?? []
        let list = arr.compactMap { d -> (name: String, ssid: String?, kill: Bool)? in
            guard let n = d["name"] as? String else { return nil }
            return (n, d["ssid"] as? String, d["killSwitch"] as? Bool ?? false)
        }
        return (list, obj["active"] as? String, obj["auto"] as? Bool ?? false)
    }

    @discardableResult public func applyProfile(_ name: String) async -> Bool {
        (await post("/api/profiles/apply", ["name": name])) != nil
    }

    @discardableResult public func setKillSwitch(_ on: Bool) async -> Bool {
        (await post("/api/killswitch", ["value": on])) != nil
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
