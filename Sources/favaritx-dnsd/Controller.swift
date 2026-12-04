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
                                 log: queries, enabled: s.enabled, mode: s.mode)
    }

    func start() throws {   // throws reserved for future bootstrap failures
        blocklist.load(paths: paths, settings: settings)
        Log.shared.info("llistes carregades: \(blocklist.rulesCount) dominis (\(blocklist.stats))")
        // El mode només sortia al registre quan canviava per l'API: si el
        // dimoni arrencava amb `monitor` desat, al fitxer no n'hi havia ni rastre
        // i calia preguntar-ho a /api/status per saber què estava fent de debò.
        let modeInfo = settings.mode == .monitor
            ? "mode monitor: ho apunta com a would_block i deixa passar"
            : "mode enforcing: bloqueja"
        Log.shared.info("\(modeInfo)\(settings.enabled ? "" : " (protecció en pausa)")")

        if blocklist.rulesCount == 0 {
            Task { await self.downloadLists() }
        }
        startListUpdater()
        if PF.isRoot {
            if settings.stealDNS {
                DNSConfig.saveBackup(paths)
                // Resolem el nostre propi DoH ABANS d'apuntar-hi el sistema: si
                // no, quan el sistema pregunti pel host del DoH ens ho preguntarà
                // a nosaltres i no en sortirem mai.
                resolver.doh.bootstrap()
                let n = DNSConfig.enforce(paths: paths, keepFallback: settings.dnsFallback)
                Log.shared.info("DNS del sistema apuntat a 127.0.0.1 (\(n) serveis, reserva: \(settings.dnsFallback ? "sí" : "no"))")
                startDNSWatchdog()
            }
            // Si el mode estricte va quedar desat i no hi ha cap VPN (per
            // exemple després de reiniciar), es desarma abans d'aplicar res:
            // per això tornem a llegir la configuració just després.
            bootKillSwitchCheck()
            let bootSettings = snapshot()
            let r = PF.apply(settings: bootSettings, paths: paths, localPort: port)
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
            let n = DNSConfig.enforce(paths: paths, keepFallback: s.dnsFallback)
            if n > 0 { Log.shared.info("DNS reorganitzat a \(n) serveis") }
            checkDoHHealth(s)
        }
        if s.enabled { autoSelectProfile() }
        checkKillSwitch(s)
    }

    // MARK: salut del DoH

    /// Comprovacions seguides amb el DoH caigut abans de posar-hi reserva.
    static let dohFailOpenChecks = 3

    private var dohFailures = 0

    /// Si el DNS del sistema apunta només a nosaltres i el DoH no respon, el
    /// Mac es queda sense resoldre absolutament res: ni tan sols pot arribar al
    /// servidor DoH. En aquest cas tornem a posar els servidors originals de
    /// reserva (sense deixar de filtrar) i, quan el DoH torna, els treiem.
    private func checkDoHHealth(_ s: Settings) {
        if resolver.doh.lastError != nil {
            dohFailures += 1
            guard dohFailures >= Controller.dohFailOpenChecks, !s.dnsFallback else { return }
            dohFailures = 0
            let n = DNSConfig.enforce(paths: paths, keepFallback: true)
            Log.shared.warn("el DoH no respon (\(resolver.doh.lastError ?? "?")): poso els servidors originals de reserva (\(n) serveis)")
        } else if dohFailures > 0 {
            dohFailures = 0
            guard !s.dnsFallback else { return }
            let n = DNSConfig.enforce(paths: paths, keepFallback: false)
            Log.shared.info("DoH recuperat: trec la reserva (\(n) serveis)")
        }
    }

    // MARK: mode estricte

    /// Quant de temps tolerem el mode estricte sense cap túnel aixecat abans
    /// de desarmar-lo. És una xarxa de seguretat, no una comoditat: amb les
    /// regles antigues, un kill switch activat sense VPN deixava el Mac sense
    /// xarxa i l'usuari només en podia sortir desinstal·lant.
    static let killSwitchGrace: TimeInterval = 300

    /// Fitxer d'emergència. Si existeix, el mode estricte es desarma tot sol:
    ///   sudo touch /usr/local/etc/favaritx/disable-killswitch
    /// Serveix quan no hi ha accés al panell o la UI no respon.
    static let panicFile = "disable-killswitch"

    private var noTunnelSince: Date?
    /// Darrera signatura d'interfícies amb què es van carregar les regles.
    private var lastIfaceSignature = ""

    /// En arrencar, el mode estricte només es manté si hi ha una VPN aixecada.
    ///
    /// És exactament el cas que va deixar un usuari sense xarxa: kill switch
    /// desat a settings.json, Mac reiniciat, cap VPN i cap manera de sortir-ne.
    private func bootKillSwitchCheck() {
        let s = snapshot()
        guard s.enabled, s.killSwitch else { return }
        let tunnels = PF.vpnInterfaces()
        let services = PF.connectedVPNServices()
        if VPNPolicy.vpnUp(services: services, tunnels: tunnels) {
            Log.shared.info("mode estricte armat (\(vpnDescription(services: services, tunnels: tunnels)))")
        } else {
            disarmKillSwitch("arrencada sense cap VPN connectada")
        }
    }

    /// Com es diu el que tenim, per al registre: el nom del servei si en sabem
    /// i, si no, els tunels que hi ha.
    private func vpnDescription(services: [String]?, tunnels: [String]) -> String {
        if let services, !services.isEmpty { return "VPN: \(services.joined(separator: ", "))" }
        if !tunnels.isEmpty { return "tunels \(tunnels.joined(separator: ", ")) (cap servei VPN connectat)" }
        return "cap VPN"
    }

    private func checkKillSwitch(_ s: Settings) {
        guard s.enabled, s.killSwitch else {
            noTunnelSince = nil
            return
        }

        // 1. ordre d'emergència per fitxer
        let panic = paths.home.appendingPathComponent(Controller.panicFile)
        if FileManager.default.fileExists(atPath: panic.path) {
            try? FileManager.default.removeItem(at: panic)
            disarmKillSwitch("fitxer d'emergència trobat (\(Controller.panicFile))")
            return
        }

        // 2. sense VPN: comptem quants minuts fa que dura. Private Relay és un
        //    utun però no és una VPN; si comptés, el mode estricte no es
        //    desarmaria mai i quedaria permès el túnel d'Apple.
        let tunnels = PF.vpnInterfaces()
        let services = PF.connectedVPNServices()
        if !VPNPolicy.vpnUp(services: services, tunnels: tunnels) {
            let now = Date()
            if let since = noTunnelSince {
                if now.timeIntervalSince(since) >= Controller.killSwitchGrace {
                    let min = Int(Controller.killSwitchGrace / 60)
                    disarmKillSwitch("cap VPN aixecada des de fa \(min) min")
                    return
                }
            } else {
                noTunnelSince = now
                let min = Int(Controller.killSwitchGrace / 60)
                Log.shared.warn("mode estricte sense cap VPN aixecada; si continua així es desarmarà en \(min) min")
            }
        } else if noTunnelSince != nil {
            noTunnelSince = nil
            Log.shared.info("VPN detectada: \(vpnDescription(services: services, tunnels: tunnels))")
        }

        // 3. refresquem les regles només si ha canviat alguna cosa que hi
        //    influeixi. Abans es recarregaven els dos anchors cada 60 segons:
        //    1.440 escriptures atòmiques i càrregues de pf al dia per res.
        let sig = ifaceSignature()
        lock.lock(); let last = lastIfaceSignature; lock.unlock()
        guard sig != last else { return }
        lock.lock(); lastIfaceSignature = sig; lock.unlock()
        let cur = snapshot()
        let r = PF.apply(settings: cur, paths: paths, localPort: port)
        if !r.ok { lastError = r.output; Log.shared.warn("pf: \(r.output)") }
    }

    /// Interfícies que decideixen les regles (físiques i túnels). Si no canvia,
    /// no hi ha res a tornar a carregar.
    private func ifaceSignature() -> String {
        PF.physicalInterfaces().joined(separator: ",")
            + "|" + PF.vpnInterfaces().joined(separator: ",")
    }

    /// Desarma el mode estricte i ho deixa dit al registre i a settings.json.
    private func disarmKillSwitch(_ reason: String) {
        var s = snapshot()
        guard s.killSwitch else { return }
        s.killSwitch = false
        noTunnelSince = nil
        lock.lock(); settings = s; lock.unlock()
        try? s.save(paths)
        _ = PF.apply(settings: s, paths: paths, localPort: port)
        Log.shared.warn("mode estricte desactivat automàticament: \(reason)")
    }

    /// SSID de la wifi activa (nil si vas per cable).
    ///
    /// Mirem totes les interficies `en*` i no només `en0`: en diversos Macs el
    /// wifi és `en1`, i amb cable i wifi alhora `en0` pot ser el cable.
    func currentSSID() -> String? {
        for iface in WiFi.candidateInterfaces() {
            let out = PF.run("/usr/sbin/ipconfig", ["getsummary", iface]).output
            if let ssid = WiFi.ssid(fromSummary: out) { return ssid }
        }
        return nil
    }

    /// Aplica el perfil de la xarxa on som, o torna a la configuració de sempre
    /// si no n'hi ha cap.
    ///
    /// Abans, quan l'SSID no coincidia amb cap perfil es feia `return`: el
    /// perfil anterior es quedava aplicat per sempre, i si duia el kill switch,
    /// canviar de wifi et deixava el mode estricte posat en una xarxa on no
    /// tocava.
    func autoSelectProfile() {
        let s = snapshot()
        guard s.autoProfiles, !s.profiles.isEmpty else { return }
        guard let ssid = currentSSID() else { return }

        var ns = s
        if let match = s.profiles.first(where: { $0.ssid == ssid }) {
            guard s.activeProfile != match.name else { return }
            ns.applyProfile(match)
            Log.shared.info("xarxa \(ssid): aplico el perfil \(match.name)")
        } else if s.activeProfile != nil || s.profileBase != nil {
            guard ns.revertProfile() else { return }
            Log.shared.info("xarxa \(ssid): cap perfil, torno a la configuració de sempre")
        } else {
            return
        }

        lock.lock(); settings = ns; lock.unlock()
        try? ns.save(paths)
        afterSettingsChange(ns)
    }

    func afterSettingsChange(_ s: Settings) {
        resolver.doh.setEndpoints(s.dohEndpoints)
        resolver.doh.bootstrap()
        resolver.enabled = s.enabled
        resolver.mode = s.mode
        blocklist.setUserBlocks(s.blockRules.map { $0.domain })
        reloadLists()
        applyPF()
    }

    /// Aplica les regles d'usuari en calent, sense rellegir les llistes del disc.
    private func applyRules(_ s: Settings) {
        blocklist.setAllowlist(s.allowlist)
        blocklist.setUserBlocks(s.blockRules.map { $0.domain })
        cache.flush()
    }

    /// Afegeix una regla (permetre o blocar) i la deixa aplicada.
    private func addRule(domain raw: String, action: Rule.Action, note: String?) -> (Int, Any) {
        guard let d = Blocklist.normalize(raw) else {
            return (400, ["error": "domini invalid: \(raw)"])
        }
        var s = snapshot()
        let changed = s.addRule(Rule(domain: d, action: action, at: Date(), note: note))
        lock.lock(); settings = s; lock.unlock()
        try? s.save(paths)
        applyRules(s)
        Log.shared.info("regla \(action.rawValue): \(d)")
        return (200, ["ok": true, "changed": changed, "rules": s.rules.count,
                      "allowlist": s.allowlist,
                      "blocked": s.blockRules.map { $0.domain }])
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
        // acabem de carregar-les: el vigilant no les ha de tornar a carregar
        let sig = ifaceSignature()
        lock.lock(); lastIfaceSignature = sig; lock.unlock()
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
                "dohError": resolver.doh.lastError as Any? ?? NSNull(),
                "pfHooked": PF.pfConfHooked(),
                "dnsLocal": DNSConfig.isPointingToLocal,
                "pfRoot": PF.isRoot,
                "interfaces": PF.activeInterfaces(),
                "lastError": lastError as Any? ?? NSNull(),
                "killSwitch": s.killSwitch,
                "mode": s.mode.rawValue,
                "userRules": s.rules.count,
                "vpn": PF.vpnInterfaces(),
                "vpnServices": PF.connectedVPNServices() ?? [],
                "killSwitchAllow": s.killSwitchAllow,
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
            guard let raw = o?["ip"] as? String, !raw.isEmpty else { return (400, ["error": "falta ip"]) }
            // La IP acaba dins un fitxer que llegeix pfctl: ha de ser una
            // adreca de veritat, no una cadena que hi assembli.
            guard let ip = PF.validBlocked([raw]).first else {
                return (400, ["error": "adreca no valida: \(raw)"])
            }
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
            // El token de l'API és llegible per qualsevol usuari del grup staff
            // i el dimoni corre com a root: sense aquesta comprovació això era
            // un kill d'arrel a l'abast de tothom. Només l'usuari de la sessió.
            let session = RunningApps.consoleUID()
            let owner = RunningApps.ownerUID(of: pid)
            guard let session, KillPolicy.mayKill(pid: pid, consoleUID: session, ownerUID: owner) else {
                let uidText = owner.map { String($0) } ?? "?"
                let sessionText = session.map { String($0) } ?? "?"
                Log.shared.warn("tancament denegat del proces \(pid) (uid \(uidText), sessio \(sessionText))")
                return (403, ["error": "aquest proces no es de l'usuari de la sessio"])
            }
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
            s.applyProfile(prof)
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
            noTunnelSince = nil
            applyPF()
            let vpn = PF.vpnInterfaces()
            if value && vpn.isEmpty {
                let min = Int(Controller.killSwitchGrace / 60)
                Log.shared.warn("mode estricte activat sense cap VPN: la xarxa queda tallada fins que n'hi hagi una (o \(min) min)")
            }
            Log.shared.info("mode estricte \(value ? "activat" : "desactivat")")
            return (200, ["killSwitch": value, "vpn": vpn, "allow": s.killSwitchAllow])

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
            guard let raw = obj?["domain"] as? String else { return (400, ["error": "falta domain"]) }
            return addRule(domain: raw, action: .allow, note: nil)

        case ("POST", "/api/rules"):
            let o = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            guard let raw = o?["domain"] as? String else { return (400, ["error": "falta domain"]) }
            let name = (o?["action"] as? String) ?? "allow"
            guard let action = Rule.Action(rawValue: name) else {
                return (400, ["error": "action ha de ser allow o block"])
            }
            return addRule(domain: raw, action: action, note: o?["note"] as? String)

        case ("GET", "/api/rules"):
            let s = snapshot()
            let list: [[String: Any]] = s.rules.map { r in
                ["domain": r.domain,
                 "action": r.action.rawValue,
                 "at": r.at.map { Int($0.timeIntervalSince1970) } ?? NSNull(),
                 "note": r.note as Any? ?? NSNull()]
            }
            return (200, ["rules": list, "allowlist": s.allowlist,
                          "blocked": s.blockRules.map { $0.domain }])

        case ("POST", "/api/rules/remove"):
            let o = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            guard let raw = o?["domain"] as? String, let d = Blocklist.normalize(raw) else {
                return (400, ["error": "domini invalid"])
            }
            let name = (o?["action"] as? String) ?? "allow"
            guard let action = Rule.Action(rawValue: name) else {
                return (400, ["error": "action ha de ser allow o block"])
            }
            var s = snapshot()
            let removed = s.removeRule(domain: d, action: action)
            lock.lock(); settings = s; lock.unlock()
            try? s.save(paths)
            applyRules(s)
            return (200, ["ok": true, "removed": removed, "rules": s.rules.count])

        case ("POST", "/api/mode"):
            let o = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            let name = (o?["mode"] as? String) ?? (snapshot().mode == .monitor ? "enforcing" : "monitor")
            guard let m = DNSMode(rawValue: name) else {
                return (400, ["error": "mode ha de ser enforcing o monitor"])
            }
            var s = snapshot()
            s.mode = m
            lock.lock(); settings = s; lock.unlock()
            try? s.save(paths)
            resolver.mode = m
            Log.shared.info("mode \(m.rawValue)")
            return (200, ["mode": m.rawValue])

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
                "killSwitchAllow": s.killSwitchAllow,
                "presets": Settings.presets,
            ])

        case ("POST", "/api/settings"):
            guard let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] else {
                return (400, ["error": "json invalid"])
            }
            // L'API és accessible a qualsevol usuari amb el token (grup staff).
            // customDoH, stealDNS i redirectDNS només es poden canviar editant
            // settings.json com a root: un servidor DoH arbitrari segrestaria tot el DNS.
            let sensitive = ["customDoH", "stealDNS", "redirectDNS", "killSwitchAllow"].filter { obj[$0] != nil }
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
