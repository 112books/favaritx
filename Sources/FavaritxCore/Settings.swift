import Foundation

public struct Settings: Codable, Sendable {
    public var enabled: Bool
    public var upstream: String
    public var customDoH: String?
    public var allowlist: [String]
    public var enabledLists: [String]
    public var port: UInt16
    public var apiPort: UInt16
    public var blockDoT: Bool
    public var redirectDNS: Bool
    public var stealDNS: Bool

    public init(enabled: Bool = true,
                upstream: String = "quad9",
                customDoH: String? = nil,
                allowlist: [String] = [],
                enabledLists: [String] = Settings.builtinLists.keys.sorted(),
                port: UInt16 = 53,
                apiPort: UInt16 = 8471,
                blockDoT: Bool = true,
                // les regles rdr no capturen el trànsit del propi Mac (vegeu README);
                // només servien per redirigir consultes d'altres equips al proxy
                redirectDNS: Bool = false,
                stealDNS: Bool = true) {
        self.enabled = enabled
        self.upstream = upstream
        self.customDoH = customDoH
        self.allowlist = allowlist
        self.enabledLists = enabledLists
        self.port = port
        self.apiPort = apiPort
        self.blockDoT = blockDoT
        self.redirectDNS = redirectDNS
        self.stealDNS = stealDNS
    }

    public static let presets: [String: String] = [
        "quad9": "https://dns.quad9.net/dns-query",
        "cloudflare": "https://cloudflare-dns.com/dns-query",
        "mullvad": "https://dns.mullvad.net/dns-query",
        "adguard": "https://dns.adguard-dns.com/dns-query",
    ]

    public static let builtinLists: [String: String] = [
        "stevenblack": "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts",
        "1hosts-lite": "https://raw.githubusercontent.com/badmojr/1Hosts/master/Lite/hosts.txt",
    ]

    /// Un servidor DoH propi ha de ser https amb host; altrament les consultes
    /// viatjarien en clar o cap a qualsevol lloc.
    public static func validDoH(_ s: String) -> URL? {
        guard let u = URL(string: s), u.scheme?.lowercased() == "https",
              let h = u.host, !h.isEmpty else { return nil }
        return u
    }

    public var dohEndpoints: [URL] {
        if upstream == "custom", let c = customDoH, let u = Settings.validDoH(c) { return [u] }
        if let u = URL(string: Settings.presets[upstream] ?? "") { return [u] }
        return [URL(string: Settings.presets["quad9"]!)!]
    }

    public var dohHost: String {
        dohEndpoints.first?.host ?? "?"
    }

    public static func load(_ paths: FavaritxPaths) -> Settings {
        guard let data = try? Data(contentsOf: paths.settings),
              let s = try? JSONDecoder().decode(Settings.self, from: data) else {
            return Settings()
        }
        return s
    }

    public func save(_ paths: FavaritxPaths) throws {
        try paths.ensureDirs()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: paths.settings, options: .atomic)
    }
}
