import Foundation

/// Thin wrapper around pfctl.
///
/// macOS pf is strict about ruleset ordering: translation rules (rdr) must be
/// declared before filtering rules. A single anchor cannot hold both, so we use
/// two anchor points:
///   com.favaritx/rdr     -> referenced by rdr-anchor (inserted after Apple's)
///   com.favaritx/filter  -> referenced by anchor      (inserted after Apple's)
public enum PF {
    public static let anchorRDR = "com.favaritx/rdr"
    public static let anchorFilter = "com.favaritx/filter"

    public struct Result {
        public let ok: Bool
        public let output: String
        public init(ok: Bool, output: String) { self.ok = ok; self.output = output }
    }

    public static var isRoot: Bool { getuid() == 0 }

    /// Comodins d'interficie dels tunels de VPN.
    ///
    /// pf els desa com a patro i els torna a resoldre a cada paquet
    /// (`pfctl -nv` mostra `on utun*` tal qual), aixi que un tunel que
    /// s'aixequi DESPRES de carregar les regles tambe hi entra. Aixo es el que
    /// fa possible que el kill switch no es tanqui la porta a si mateix.
    public static let tunnelPatterns = ["utun*", "ipsec*", "ppp*"]

    // MARK: - interficies

    /// Adreca en text, per poder distingir l'enllac local IPv6 (fe80::).
    private static func numericHost(_ addr: UnsafeMutablePointer<sockaddr>) -> String? {
        var host = [CChar](repeating: 0, count: 1025)   // NI_MAXHOST
        let rc = getnameinfo(addr, socklen_t(addr.pointee.sa_len),
                             &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
        guard rc == 0 else { return nil }
        return String(cString: host)
    }

    /// Noms d'interficie aixecats i no loopback amb adreca de la familia
    /// indicada (o de qualsevol familia si `family` es nil).
    private static func interfaceNames(family: Int32?, ignoreLinkLocal: Bool) -> [String] {
        var names: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return names }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let i = cur.pointee
            ptr = i.ifa_next
            guard let addr = i.ifa_addr else { continue }
            let flags = Int32(bitPattern: i.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            let af = Int32(addr.pointee.sa_family)
            if let family {
                guard af == family else { continue }
            } else {
                guard af == AF_INET || af == AF_INET6 else { continue }
                if ignoreLinkLocal, af == AF_INET6, let h = numericHost(addr), h.hasPrefix("fe80:") {
                    continue
                }
            }
            let name = String(cString: i.ifa_name)
            if !names.contains(name) { names.append(name) }
        }
        return names.sorted()
    }

    /// Interficies on redirigim el DNS: aixecades, no loopback, IPv4.
    public static func activeInterfaces() -> [String] {
        interfaceNames(family: AF_INET, ignoreLinkLocal: false)
    }

    /// Interficies fisiques: per aqui no ha de sortir res en mode estricte.
    public static func physicalInterfaces() -> [String] {
        activeInterfaces().filter { $0.hasPrefix("en") || $0.hasPrefix("ppp") }
    }

    /// Tunels amb adreca util: senyal que hi ha una VPN aixecada.
    ///
    /// Els utun que macOS crea per als seus serveis (iCloud, Handoff...) estan
    /// aixecats sempre pero nomes porten enllac local, aixi que no compten:
    /// si ho fessin, el mode estricte no s'armaria mai i no es desarmaria mai.
    ///
    /// Atencio: aixo diu si hi ha tunels, no si hi ha VPN. Private Relay tambe
    /// es un utun. Per decidir si el mode estricte es pot desarmar mana
    /// connectedVPNServices().
    public static func vpnInterfaces() -> [String] {
        interfaceNames(family: nil, ignoreLinkLocal: true).filter { name in
            tunnelPatternsWithoutStar.contains { name.hasPrefix($0) }
        }
    }

    private static var tunnelPatternsWithoutStar: [String] {
        tunnelPatterns.map { String($0.dropLast()) }
    }

    /// Serveis VPN connectats segons el sistema (scutil --nc list).
    ///
    /// nil = no ho hem pogut consultar. Buit = cap VPN connectada, encara que
    /// hi hagi tunels aixecats (Private Relay, Handoff...).
    public static func connectedVPNServices() -> [String]? {
        let r = run("/usr/sbin/scutil", ["--nc", "list"])
        guard r.ok, r.output.contains("network connection services") else { return nil }
        return VPNService.connected(from: r.output)
    }

    // MARK: - regles

    /// Translation rules: send every DNS query to the local proxy.
    public static func rulesRDR(settings: Settings, localPort: UInt16) -> String {
        var lines = ["# Favaritx - regles de traduccio (rdr). No editar a ma."]
        guard settings.redirectDNS else { return merge(lines) }
        let ifs = activeInterfaces()
        for i in (ifs.isEmpty ? ["en0"] : ifs) {
            for proto in ["udp", "tcp"] {
                lines.append("rdr pass on \(i) inet proto \(proto) from any to any port 53 -> 127.0.0.1 port \(localPort)")
            }
        }
        return merge(lines)
    }

    /// Objectiu d'una excepcio del mode estricte (`killSwitchAllow`).
    public struct AllowTarget: Equatable {
        public let host: String      // adreca o xarxa, ja validada
        public let port: String?     // nil = qualsevol port (IPv6 no accepta port)
        public let isIPv6: Bool
    }

    /// Adreca IPv4/IPv6 o xarxa CIDR valida. Ho comprovem amb inet_pton i no
    /// amb expressions regulars: el que acaba dins d'una regla de pf ha de ser
    /// una adreca de veritat, no una cadena que hi assembli.
    public static func isValidIP(_ s: String) -> Bool {
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return false }
        let addr = String(parts[0])
        guard !addr.isEmpty, addr.utf8.count <= 45 else { return false }
        var v4 = in_addr()
        var v6 = in6_addr()
        let isV4 = inet_pton(AF_INET, addr, &v4) == 1
        let isV6 = isV4 ? false : inet_pton(AF_INET6, addr, &v6) == 1
        guard isV4 || isV6 else { return false }
        if parts.count == 2 {
            guard let prefix = Int(String(parts[1])), prefix >= 0,
                  prefix <= (isV4 ? 32 : 128) else { return false }
        }
        return true
    }

    /// Valida una entrada de `killSwitchAllow`.
    ///
    /// Formats acceptats: `203.0.113.5`, `198.51.100.0/24`,
    /// `203.0.113.5:51820` (IPv4 o CIDR IPv4 amb port) i IPv6 o CIDR IPv6
    /// sense port. Qualsevol altra cosa es descarta: mai no ha d'arribar
    /// brossa a un fitxer de regles.
    public static func parseAllowTarget(_ raw: String) -> AllowTarget? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.utf8.count <= 64 else { return nil }

        var port: String?
        if text.contains(":"), !isValidIP(text) {
            // "203.0.113.5:51820": IPv4 (o CIDR IPv4) amb port
            guard let colon = text.lastIndex(of: ":") else { return nil }
            let host = String(text[text.startIndex..<colon])
            let rawPort = String(text[text.index(after: colon)...])
            guard let n = Int(rawPort), (1...65535).contains(n), isValidIP(host) else { return nil }
            text = host
            port = String(n)
        }
        guard isValidIP(text) else { return nil }
        return AllowTarget(host: text, port: port, isIPv6: text.contains(":"))
    }

    /// Excepcions del mode estricte: el servidor de la VPN ha de poder rebre
    /// l'encapsulament. Sense aixo la VPN no arrenca mai i el kill switch
    /// deixa el Mac sense xarxa fins a desinstal·lar-lo.
    static func endpointRules(_ entries: [String], on: String) -> [String] {
        var lines: [String] = []
        for raw in entries {
            guard let t = parseAllowTarget(raw) else { continue }
            let af = t.isIPv6 ? " inet6" : ""
            if let p = t.port {
                lines.append("pass out quick on \(on)\(af) proto { tcp udp } to \(t.host) port \(p)")
            } else {
                lines.append("pass out quick on \(on)\(af) from any to \(t.host)")
            }
        }
        return lines
    }

    /// Regles del mode estricte.
    ///
    /// El kill switch anterior bloquejava `{ en0 en1 ... }` i prou. Tenia dos
    /// efectes letals: (1) tambe bloquejava l'encapsulament de la propia VPN,
    /// que surt per la interficie fisica, de manera que el tunel no es podia
    /// ni aixecar; i (2) no deixava ni DHCP ni IPv6, aixi que el Mac podia
    /// perdre l'adreca. Aqui la logica s'inverteix: el que queda bloquejat es
    /// tot, i s'obre nomes el transit imprescindible (tunels, DHCP, IPv6,
    /// IPsec i els servidors de VPN declarats). La llista blanca invertida
    /// tambe tapa interficies que abans no blocavem (bridge0, awdl0...), que
    /// eren una fuita real del mode estricte.
    public static func killSwitchRules(allow: [String] = []) -> [String] {
        var lines = ["# mode estricte: nomes surt transit pels tunels de VPN"]
        lines.append("pass out quick on { \(tunnelPatterns.joined(separator: " ")) } all")

        let phys = physicalInterfaces()
        if !phys.isEmpty {
            let on = "{ \(phys.joined(separator: " ")) }"
            lines.append("# DHCP: sense aixo el Mac perd l'adreca i no torna la xarxa")
            lines.append("pass out quick on \(on) proto udp from any port 68 to any port 67")
            lines.append("# IPv6: sense ND/RA es trenca la connectivitat IPv6 del tot")
            lines.append("pass out quick on \(on) inet6 proto icmp6 all")
            lines.append("# IPsec: el transit del tunel viatja per la interficie fisica")
            lines.append("pass out quick on \(on) proto esp all")
            lines.append("pass out quick on \(on) proto udp from any to any port { 500, 4500 }")
            lines.append(contentsOf: endpointRules(allow, on: on))
        }

        lines.append("# la resta, a fora (les regles pass de dalt son quick)")
        lines.append("block drop out quick all")
        return lines
    }

    /// Filtering rules: kill switch, blocklist d'endpoints i DNS-over-TLS.
    public static func rulesFilter(settings: Settings) -> String {
        var lines = ["# Favaritx - regles de filtratge. No editar a ma."]

        // taula d'endpoints tallats des del panell
        lines.append("table <favaritx_blocked> persist")

        // el proxy local ha de poder respondre sempre
        lines.append("pass out quick on lo0 all")

        if settings.killSwitch {
            lines.append(contentsOf: killSwitchRules(allow: settings.killSwitchAllow))
        }

        if settings.blockDoT {
            // sense "inet": cobreix IPv4 i IPv6
            lines.append("block drop out quick proto tcp from any to any port 853")
            lines.append("block drop out quick proto udp from any to any port 853")
        }

        lines.append("block drop out quick inet from any to <favaritx_blocked>")
        return merge(lines)
    }

    private static func merge(_ lines: [String]) -> String {
        lines.joined(separator: "\n") + "\n"
    }

    // MARK: - aplicacio

    /// Adreces que poden entrar a la taula de pf, en l'ordre donat i sense
    /// duplicats. `pfctl -T replace -f` llegeix un fitxer de text: si hi entra
    /// una línia que no és cap adreça, la taula queda mal formada i el bloqueig
    /// dels endpoints deixa de funcionar sense que res ho digui.
    public static func validBlocked(_ ips: [String]) -> [String] {
        var out: [String] = []
        for raw in ips {
            let s = raw.trimmingCharacters(in: .whitespaces)
            guard isValidIP(s), !out.contains(s) else { continue }
            out.append(s)
        }
        return out
    }

    /// Substitueix el contingut de la taula d'endpoints bloquejats.
    @discardableResult
    public static func setBlocked(_ ips: [String], paths: FavaritxPaths) -> Result {
        guard isRoot else { return Result(ok: false, output: "cal root") }
        let file = paths.home.appendingPathComponent("blocked.txt")
        let clean = validBlocked(ips)
        let text = clean.isEmpty ? "" : clean.joined(separator: "\n") + "\n"
        try? text.write(to: file, atomically: true, encoding: .utf8)
        let r = run("/sbin/pfctl", ["-a", anchorFilter, "-t", "favaritx_blocked", "-T", "replace", "-f", file.path])
        return r
    }

    /// Escriu i carrega els anchors de pf.
    ///
    /// Les regles es validen amb `pfctl -n` (que no necessita root) ABANS de
    /// tocar les que hi ha en marxa: un anchor amb un error de sintaxi deixa
    /// el tallafoc en un estat que l'usuari no pot desfer des del panell.
    @discardableResult
    public static func apply(settings: Settings, paths: FavaritxPaths, localPort: UInt16) -> Result {
        let rdrText = rulesRDR(settings: settings, localPort: localPort)
        let filterText = rulesFilter(settings: settings)

        // 1. validem sobre fitxers temporals, abans d'escriure res definitiu
        let checks = [(rdrText, paths.home.appendingPathComponent("anchor-rdr.check"), anchorRDR),
                      (filterText, paths.home.appendingPathComponent("anchor-filter.check"), anchorFilter)]
        defer { for (_, file, _) in checks { try? FileManager.default.removeItem(at: file) } }
        for (text, file, anchor) in checks {
            do {
                try paths.ensureDirs()
                try text.write(to: file, atomically: true, encoding: .utf8)
            } catch {
                return Result(ok: false, output: "no s'han pogut escriure els anchors: \(error.localizedDescription)")
            }
            let v = run("/sbin/pfctl", ["-a", anchor, "-n", "-f", file.path])
            if !v.ok {
                return Result(ok: false, output: "regles invalides a \(anchor): \(v.output)")
            }
        }

        // 2. les desades als fitxers que carrega /etc/pf.conf
        do {
            try rdrText.write(to: paths.anchorRDR, atomically: true, encoding: .utf8)
            try filterText.write(to: paths.anchorFilter, atomically: true, encoding: .utf8)
        } catch {
            return Result(ok: false, output: "no s'han pogut escriure els anchors: \(error.localizedDescription)")
        }

        guard isRoot else {
            return Result(ok: false, output: "cal root per aplicar regles pf (escrits a \(paths.home.path))")
        }

        // 3. carreguem els anchors en marxa
        let r1 = run("/sbin/pfctl", ["-a", anchorRDR, "-f", paths.anchorRDR.path])
        let r2 = run("/sbin/pfctl", ["-a", anchorFilter, "-f", paths.anchorFilter.path])
        _ = run("/sbin/pfctl", ["-e"])
        // les taules es perden en recarregar l'anchor: les tornem a omplir
        _ = setBlocked(settings.blockedEndpoints, paths: paths)
        let ok = r1.ok && r2.ok
        return Result(ok: ok, output: [r1.output, r2.output].joined().trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @discardableResult
    public static func flush() -> Result {
        guard isRoot else { return Result(ok: false, output: "cal root") }
        let r1 = run("/sbin/pfctl", ["-a", anchorRDR, "-F", "rules"])
        let r2 = run("/sbin/pfctl", ["-a", anchorFilter, "-F", "rules"])
        return Result(ok: r1.ok && r2.ok, output: r1.output + r2.output)
    }

    public static func status() -> String {
        run("/sbin/pfctl", ["-s", "info"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func loadedRules() -> String {
        let a = run("/sbin/pfctl", ["-a", anchorRDR, "-s", "rules"]).output
        let b = run("/sbin/pfctl", ["-a", anchorFilter, "-s", "rules"]).output
        return [a, b].joined()
    }

    /// Whether /etc/pf.conf references our anchor points at all.
    public static func pfConfHooked() -> Bool {
        guard let text = try? String(contentsOfFile: "/etc/pf.conf", encoding: .utf8) else { return false }
        return text.contains("com.favaritx/rdr") && text.contains("com.favaritx/filter")
    }

    /// Treu l'avís que `pfctl -f` escriu SEMPRE per stderr.
    ///
    /// Abans, si la sortida contenia aquest avís es descartava tota sencera:
    /// els errors de sintaxi de veritat tambe desapareixien i qui cridava
    /// l'API només veia una cadena buida.
    static func tidy(_ out: String) -> String {
        out.split(separator: "\n")
            .filter { line in
                let l = line.lowercased()
                return !l.contains("use of -f option")
                    && !l.contains("present in the main ruleset")
                    && !l.contains("see /etc/pf.conf")
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    public static func run(_ path: String, _ args: [String]) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let out = String(decoding: data, as: UTF8.self)
            return Result(ok: p.terminationStatus == 0, output: tidy(out))
        } catch {
            return Result(ok: false, output: error.localizedDescription)
        }
    }
}
