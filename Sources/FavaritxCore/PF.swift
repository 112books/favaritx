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
    }

    public static var isRoot: Bool { getuid() == 0 }

    /// Interfaces we should redirect DNS on: up, non-loopback, IPv4.
    public static func activeInterfaces() -> [String] {
        var names: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return names }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let i = cur.pointee
            if let addr = i.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let flags = Int32(bitPattern: i.ifa_flags)
                if (flags & IFF_UP) != 0 && (flags & IFF_LOOPBACK) == 0 {
                    let name = String(cString: i.ifa_name)
                    if !names.contains(name) { names.append(name) }
                }
            }
            ptr = i.ifa_next
        }
        return names.sorted()
    }

    /// Translation rules: send every DNS query to the local proxy.
    public static func rulesRDR(settings: Settings, localPort: UInt16) -> String {
        var lines = ["# Favaritx - regles de traduccio (rdr). No editar a ma."]
        guard settings.redirectDNS else { return lines.joined(separator: "\n") + "\n" }
        let ifs = activeInterfaces()
        for i in (ifs.isEmpty ? ["en0"] : ifs) {
            for proto in ["udp", "tcp"] {
                lines.append("rdr pass on \(i) inet proto \(proto) from any to any port 53 -> 127.0.0.1 port \(localPort)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Interfícies físiques: per aquí no ha de sortir res en mode estricte.
    public static func physicalInterfaces() -> [String] {
        activeInterfaces().filter { $0.hasPrefix("en") || $0.hasPrefix("ppp") }
    }

    /// Interfícies VPN actives (les que fan de túnel).
    public static func vpnInterfaces() -> [String] {
        activeInterfaces().filter { $0.hasPrefix("utun") || $0.hasPrefix("ipsec") }
    }

    /// Filtering rules: kill switch, blocklist d'endpoints i DNS-over-TLS.
    public static func rulesFilter(settings: Settings) -> String {
        var lines = ["# Favaritx - regles de filtratge. No editar a ma."]

        // taula d'endpoints tallats des del panell
        lines.append("table <favaritx_blocked> persist")

        // el proxy local ha de poder respondre sempre
        lines.append("pass out quick on lo0 all")

        if settings.killSwitch {
            lines.append("# mode estricte: si la VPN cau, no surt res per la xarxa física")
            let phys = physicalInterfaces()
            if !phys.isEmpty {
                lines.append("block drop out quick on { \(phys.joined(separator: " ")) } all")
            }
        }

        if settings.blockDoT {
            // sense "inet": cobreix IPv4 i IPv6
            lines.append("block drop out quick proto tcp from any to any port 853")
            lines.append("block drop out quick proto udp from any to any port 853")
        }

        lines.append("block drop out quick inet from any to <favaritx_blocked>")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Substitueix el contingut de la taula d'endpoints bloquejats.
    @discardableResult
    public static func setBlocked(_ ips: [String], paths: FavaritxPaths) -> Result {
        guard isRoot else { return Result(ok: false, output: "cal root") }
        let file = paths.home.appendingPathComponent("blocked.txt")
        let clean = ips.filter { !$0.isEmpty && $0.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789abcdefABCDEF.:") ) != nil }
        try? (clean.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        let r = run("/sbin/pfctl", ["-a", anchorFilter, "-t", "favaritx_blocked", "-T", "replace", "-f", file.path])
        return r
    }

    @discardableResult
    public static func apply(settings: Settings, paths: FavaritxPaths, localPort: UInt16) -> Result {
        do {
            try rulesRDR(settings: settings, localPort: localPort).write(to: paths.anchorRDR, atomically: true, encoding: .utf8)
            try rulesFilter(settings: settings).write(to: paths.anchorFilter, atomically: true, encoding: .utf8)
        } catch {
            return Result(ok: false, output: "no s'han pogut escriure els anchors: \(error.localizedDescription)")
        }
        guard isRoot else {
            return Result(ok: false, output: "cal root per aplicar regles pf (escrits a \(paths.home.path))")
        }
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
            let noisy = out.contains("Use of -f option")
            return Result(ok: p.terminationStatus == 0, output: noisy ? "" : out)
        } catch {
            return Result(ok: false, output: error.localizedDescription)
        }
    }
}
