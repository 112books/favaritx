import Foundation
import FavaritxCore

final class Controller: @unchecked Sendable {
    let paths: FavaritxPaths
    let blocklist = Blocklist()
    let cache = DNSCache()
    let queries = QueryLog()
    let resolver: Resolver
    let port: UInt16
    let apiPort: UInt16
    let dev: Bool

    private let lock = NSLock()
    private var settings: Settings
    private var _lastError: String?
    private var lastError: String? {
        get { lock.lock(); defer { lock.unlock() }; return _lastError }
        set { lock.lock(); _lastError = newValue; lock.unlock() }
    }

    init(paths: FavaritxPaths, port: UInt16, apiPort: UInt16, dev: Bool) {
        self.paths = paths
        self.port = port
        self.apiPort = apiPort
        self.dev = dev
        var s = Settings.load(paths)
        if dev {
            s.port = port
            s.apiPort = apiPort
        }
        self.settings = s
        let doh = DoHClient(endpoints: s.dohEndpoints)
        self.resolver = Resolver(blocklist: blocklist, cache: cache, doh: doh,
                                 log: queries, enabled: s.enabled)
    }

    func start() throws {   // throws reserved for future bootstrap failures
        blocklist.load(paths: paths, settings: settings)
        Log.shared.info("llistes carregades: \(blocklist.rulesCount) dominis (\(blocklist.stats))")

        if blocklist.rulesCount == 0 {
            Task { await self.downloadLists() }
        }
        startListUpdater()
        if PF.isRoot {
            if settings.stealDNS {
                DNSConfig.saveBackup(paths)
                let n = DNSConfig.enforce()
                Log.shared.info("DNS del sistema apuntat a 127.0.0.1 (\(n) serveis)")
                startDNSWatchdog()
            }
            let r = PF.apply(settings: settings, paths: paths, localPort: port)
            if !r.ok { lastError = r.output; Log.shared.warn("pf: \(r.output)") }
            if !PF.pfConfHooked() {
                Log.shared.warn("/etc/pf.conf no té l'anchor com.favaritx — executa install.sh")
            }
        } else {
            Log.shared.warn("sense root: no s'apliquen regles pf (mode desenvolupament)")
        }
    }

    private var dnsTimer: DispatchSourceTimer?

    /// Si canvia la xarxa (nou wifi, cable), tornem a apuntar el DNS local.
    private func startDNSWatchdog() {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "favaritx.dns.guard"))
        t.schedule(deadline: .now() + 60, repeating: 60)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock(); let s = self.settings; self.lock.unlock()
            guard PF.isRoot, s.enabled, s.stealDNS else { return }
            let n = DNSConfig.enforce()
            if n > 0 { Log.shared.info("DNS reorganitzat a \(n) serveis") }
        }
        t.resume()
        dnsTimer = t
    }

    // MARK: lists

    private var listTimer: DispatchSourceTimer?
    static let listMaxAge: TimeInterval = 7 * 24 * 3600

    /// Llistes absents o de fa més d'una setmana.
    func listsStale() -> Bool {
        lock.lock(); let s = settings; lock.unlock()
        let fm = FileManager.default
        for name in s.enabledLists where Settings.builtinLists[name] != nil {
            let f = paths.listsDir.appendingPathComponent("\(name).txt").path
            guard let m = (try? fm.attributesOfItem(atPath: f))?[.modificationDate] as? Date,
                  Date().timeIntervalSince(m) < Controller.listMaxAge else { return true }
        }
        return false
    }

    /// Comprova cada 6 h si cal tornar a baixar les llistes.
    private func startListUpdater() {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "favaritx.lists"))
        t.schedule(deadline: .now() + 300, repeating: 6 * 3600)
        t.setEventHandler { [weak self] in
            guard let self, self.listsStale() else { return }
            Log.shared.info("llistes antigues: actualitzant")
            Task { await self.downloadLists() }
        }
        t.resume()
        listTimer = t
    }

    func reloadLists() {
        lock.lock(); let s = settings; lock.unlock()
        blocklist.load(paths: paths, settings: s)
        cache.flush()
        Log.shared.info("llistes recarregades: \(blocklist.rulesCount) dominis")
    }

    private func snapshot() -> Settings { lock.withLock { settings } }

    func downloadLists() async {
        let s = snapshot()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: cfg)
        try? paths.ensureDirs()

        await withTaskGroup(of: Void.self) { group in
            for (name, urlStr) in Settings.builtinLists {
                guard s.enabledLists.contains(name), let url = URL(string: urlStr) else { continue }
                group.addTask {
                    do {
                        let (data, _) = try await session.data(from: url)
                        guard data.count > 1000 else { return }
                        let dest = self.paths.listsDir.appendingPathComponent("\(name).txt")
                        try data.write(to: dest, options: .atomic)
                        Log.shared.info("llista \(name): \(data.count) bytes")
                    } catch {
                        Log.shared.warn("no s'ha pogut baixar \(name): \(error.localizedDescription)")
                    }
                }
            }
        }
        self.reloadLists()
    }

    // MARK: pf

    private func applyPF() {
        lock.lock(); let s = settings; lock.unlock()
        guard PF.isRoot else { return }
        if s.enabled {
            let r = PF.apply(settings: s, paths: paths, localPort: port)
            lastError = r.ok ? nil : r.output
            if !r.ok { Log.shared.warn("pf: \(r.output)") }
        } else {
            _ = PF.flush()
        }
    }

    func shutdown() {
        if PF.isRoot {
            _ = PF.flush()
            // si no, el sistema queda apuntant a un proxy aturat (launchd no
            // reinicia una sortida neta); en tornar a arrencar es reaplica
            lock.lock(); let s = settings; lock.unlock()
            if s.stealDNS {
                let n = DNSConfig.restore(paths)
                Log.shared.info("DNS restaurat a \(n) serveis")
            }
        }
        Log.shared.info("aturament net")
    }

    // MARK: api

    func handle(_ req: HTTPServer.Request) -> (Int, Any) {
        switch (req.method, req.path) {
        case ("GET", "/api/status"):
            lock.lock(); let s = settings; lock.unlock()
            return (200, [
                "enabled": s.enabled,
                "port": Int(port),
                "apiPort": Int(apiPort),
                "upstream": s.upstream,
                "dohHost": s.dohHost,
                "rules": blocklist.rulesCount,
                "cacheEntries": cache.count,
                "counters": queries.counters(),
                "pfHooked": PF.pfConfHooked(),
                "dnsLocal": DNSConfig.isPointingToLocal,
                "pfRoot": PF.isRoot,
                "interfaces": PF.activeInterfaces(),
                "lastError": lastError as Any? ?? NSNull(),
                "lists": blocklist.stats.map { ["name": $0.key, "count": $0.value] },
                "version": "1.0",
            ])

        case ("GET", "/api/log"):
            let limit = Int(req.query["limit"] ?? "100") ?? 100
            let outcome = req.query["outcome"]
            let entries = queries.recent(limit: limit, outcome: outcome).map { $0.json }
            return (200, ["entries": entries])

        case ("POST", "/api/enabled"):
            let on = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            let value = (on?["value"] as? Bool) ?? !settingsValueEnabled()
            lock.lock(); settings.enabled = value; let s = settings; lock.unlock()
            try? s.save(paths)
            resolver.enabled = value
            applyPF()
            Log.shared.info("protecció \(value ? "activada" : "desactivada")")
            return (200, ["enabled": value])

        case ("POST", "/api/lists/reload"):
            reloadLists()
            return (200, ["ok": true, "rules": blocklist.rulesCount])

        case ("POST", "/api/lists/update"):
            Task { await self.downloadLists() }
            return (200, ["ok": true])

        case ("POST", "/api/allow"):
            let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            guard let raw = obj?["domain"] as? String, let d = Blocklist.normalize(raw) else {
                return (400, ["error": "domini invalid"])
            }
            lock.lock()
            if !settings.allowlist.contains(d) { settings.allowlist.append(d) }
            let s = settings
            lock.unlock()
            try? s.save(paths)
            blocklist.setAllowlist(s.allowlist)
            cache.flush()
            Log.shared.info("excepció afegida: \(d)")
            return (200, ["ok": true, "allowlist": s.allowlist])

        case ("GET", "/api/allow"):
            lock.lock(); let a = settings.allowlist; lock.unlock()
            return (200, ["allowlist": a])

        case ("POST", "/api/cache/flush"):
            cache.flush()
            return (200, ["ok": true])

        case ("GET", "/api/pf"):
            lock.lock(); let cur = settings; lock.unlock()
            return (200, ["rules": PF.loadedRules(),
                          "generated": PF.rulesRDR(settings: cur, localPort: port) + PF.rulesFilter(settings: cur)])

        case ("POST", "/api/pf/apply"):
            applyPF()
            return (200, ["ok": true, "status": PF.status()])

        case ("GET", "/api/settings"):
            lock.lock(); let s = settings; lock.unlock()
            return (200, [
                "upstream": s.upstream,
                "allowlist": s.allowlist,
                "enabledLists": s.enabledLists,
                "blockDoT": s.blockDoT,
                "redirectDNS": s.redirectDNS,
                "presets": Settings.presets,
            ])

        case ("POST", "/api/settings"):
            guard let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] else {
                return (400, ["error": "json invalid"])
            }
            // L'API és accessible a qualsevol usuari amb el token (grup staff).
            // customDoH, stealDNS i redirectDNS només es poden canviar editant
            // settings.json com a root: un servidor DoH arbitrari segrestaria tot el DNS.
            let sensitive = ["customDoH", "stealDNS", "redirectDNS"].filter { obj[$0] != nil }
            if !sensitive.isEmpty {
                return (403, ["error": "\(sensitive.joined(separator: ", ")) nomes es poden canviar a settings.json (root)"])
            }
            if let u = obj["upstream"] as? String, u != "custom", Settings.presets[u] == nil {
                return (400, ["error": "upstream desconegut: \(u)"])
            }
            if let l = obj["enabledLists"] as? [String], !l.allSatisfy({ Settings.builtinLists[$0] != nil }) {
                return (400, ["error": "llista desconeguda"])
            }
            lock.lock()
            if let u = obj["upstream"] as? String { settings.upstream = u }
            if let b = obj["blockDoT"] as? Bool { settings.blockDoT = b }
            if let l = obj["enabledLists"] as? [String] { settings.enabledLists = l }
            let s = settings
            lock.unlock()
            try? s.save(paths)
            (resolver.doh as DoHClient).setEndpoints(s.dohEndpoints)
            if obj["enabledLists"] != nil { reloadLists() }
            cache.flush()
            applyPF()
            return (200, ["ok": true])

        default:
            return (404, ["error": "ruta desconeguda"])
        }
    }

    private func settingsValueEnabled() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return settings.enabled
    }

    func makeHandler() -> HTTPServer.Handler {
        { [weak self] req in
            self?.handle(req) ?? (500, ["error": "aturat"])
        }
    }
}
