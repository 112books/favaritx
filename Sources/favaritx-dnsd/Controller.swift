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
        t.setEventHandler { [weak self] in self?.maintenance() }
        t.resume()
        dnsTimer = t
    }


    func maintenance() {
        let s = snapshot()
        guard PF.isRoot else { return }
        if s.enabled, s.stealDNS {
            let n = DNSConfig.enforce()
            if n > 0 { Log.shared.info("DNS reorganitzat a \(n) serveis") }
        }
        if s.enabled, s.autoProfiles, !s.profiles.isEmpty { autoSelectProfile() }
        if s.enabled, s.killSwitch {
            _ = PF.apply(settings: s, paths: paths, localPort: port)
        }
    }

    /// SSID de la wifi activa (nil si vas per cable).
    func currentSSID() -> String? {
        let out = PF.run("/usr/sbin/ipconfig", ["getsummary", "en0"]).output
        for line in out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("SSID :") {
                let v = t.dropFirst(6).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty && v != "<redacted>" { return v }
            }
        }
        return nil
    }

    func autoSelectProfile() {
        guard let ssid = currentSSID() else { return }
        let s = snapshot()
        guard let match = s.profiles.first(where: { $0.ssid == ssid }) else { return }
        guard s.activeProfile != match.name else { return }
        Log.shared.info("xarxa \(ssid): aplico el perfil \(match.name)")
        var ns = s
        apply(profile: match, to: &ns)
        ns.activeProfile = match.name
        lock.lock(); settings = ns; lock.unlock()
        try? ns.save(paths)
        afterSettingsChange(ns)
    }

    func apply(profile p: Profile, to s: inout Settings) {
        s.upstream = p.upstream
        s.enabledLists = p.enabledLists
        s.killSwitch = p.killSwitch
        s.blockDoT = p.blockDoT
    }

    func afterSettingsChange(_ s: Settings) {
        resolver.doh.setEndpoints(s.dohEndpoints)
        resolver.enabled = s.enabled
        reloadLists()
        applyPF()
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
                "killSwitch": s.killSwitch,
                "activeProfile": s.activeProfile as Any? ?? NSNull(),
                "blockedEndpoints": s.blockedEndpoints.count,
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

        case ("GET", "/api/connections"):
            let onlyExternal = (req.query["all"] ?? "0") != "1"
            var items = Connections.snapshot(force: req.query["force"] == "1")
            if onlyExternal { items = items.filter { !Connections.isLoopback($0.remote) } }
            return (200, ["connections": items.map { $0.json }])

        case ("POST", "/api/block"):
            let o = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            guard let ip = o?["ip"] as? String, !ip.isEmpty else { return (400, ["error": "falta ip"]) }
            lock.lock()
            if !settings.blockedEndpoints.contains(ip) { settings.blockedEndpoints.append(ip) }
            let s = settings
            lock.unlock()
            try? s.save(paths)
            let r = PF.setBlocked(s.blockedEndpoints, paths: paths)
            Log.shared.info("endpoint bloquejat: \(ip) (ok=\(r.ok))")
            return (200, ["ok": r.ok, "blocked": s.blockedEndpoints])

        case ("POST", "/api/unblock"):
            let o = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            guard let ip = o?["ip"] as? String else { return (400, ["error": "falta ip"]) }
            lock.lock()
            settings.blockedEndpoints.removeAll { $0 == ip }
            let s = settings
            lock.unlock()
            try? s.save(paths)
            let r = PF.setBlocked(s.blockedEndpoints, paths: paths)
            return (200, ["ok": r.ok, "blocked": s.blockedEndpoints])

        case ("POST", "/api/kill"):
            let o = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            guard let n = o?["pid"] as? Int, n > 1 else { return (400, ["error": "falta pid"]) }
            let pid = Int32(n)
            guard pid != getpid() else { return (400, ["error": "no em matis"]) }
            let ok = kill(pid, SIGTERM) == 0
            Log.shared.info("tancament del proces \(pid): \(ok ? "fet" : "error")")
            return (200, ["ok": ok])

        case ("GET", "/api/profiles"):
            let s = snapshot()
            let list: [[String: Any]] = s.profiles.map { p in
                ["name": p.name, "ssid": p.ssid as Any? ?? NSNull(),
                 "upstream": p.upstream, "killSwitch": p.killSwitch,
                 "enabledLists": p.enabledLists]
            }
            return (200, ["profiles": list, "active": s.activeProfile as Any? ?? NSNull(), "auto": s.autoProfiles])

        case ("POST", "/api/profiles"):
            let o = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            guard let arr = o?["profiles"] as? [[String: Any]] else { return (400, ["error": "falta profiles"]) }
            var list: [Profile] = []
            for d in arr {
                guard let name = d["name"] as? String, !name.isEmpty else { continue }
                list.append(Profile(name: name,
                                    ssid: d["ssid"] as? String,
                                    upstream: d["upstream"] as? String ?? "quad9",
                                    enabledLists: d["enabledLists"] as? [String] ?? Settings.builtinLists.keys.sorted(),
                                    killSwitch: d["killSwitch"] as? Bool ?? false,
                                    blockDoT: d["blockDoT"] as? Bool ?? true))
            }
            var s = snapshot()
            s.profiles = list
            if let a = o?["auto"] as? Bool { s.autoProfiles = a }
            lock.lock(); settings = s; lock.unlock()
            try? s.save(paths)
            return (200, ["ok": true, "profiles": list.count])

        case ("POST", "/api/profiles/apply"):
            let o = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            guard let name = o?["name"] as? String else { return (400, ["error": "falta name"]) }
            var s = snapshot()
            guard let prof = s.profiles.first(where: { $0.name == name }) else {
                return (404, ["error": "perfil desconegut"])
            }
            apply(profile: prof, to: &s)
            s.activeProfile = prof.name
            lock.lock(); settings = s; lock.unlock()
            try? s.save(paths)
            afterSettingsChange(s)
            Log.shared.info("perfil aplicat: \(name)")
            return (200, ["ok": true, "active": name])

        case ("POST", "/api/killswitch"):
            let o = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            let value = o?["value"] as? Bool ?? !snapshot().killSwitch
            var s = snapshot()
            s.killSwitch = value
            lock.lock(); settings = s; lock.unlock()
            try? s.save(paths)
            applyPF()
            Log.shared.info("mode estricte \(value ? "activat" : "desactivat")")
            return (200, ["killSwitch": value, "vpn": PF.vpnInterfaces()])

        case ("GET", "/api/browsers"):
            let found = BrowserAudit.run()
            var note = ""
            if found.contains(where: { !$0.readable }) {
                note = "macOS no deixa llegir la configuracio dels navegadors. Per saber si fan servir el seu propi DNS xifrat, dona Acces Total al Disc a /usr/local/libexec/favaritx/favaritx-dnsd."
            }
            return (200, ["browsers": found.map { $0.json }, "note": note])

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
