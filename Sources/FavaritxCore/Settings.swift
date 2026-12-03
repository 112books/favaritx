import Foundation

/// Els quatre camps que un perfil sobreescriu, tal com estaven abans d'aplicar
/// el primer perfil. Serveixen per poder tornar enrere quan la xarxa no en té
/// cap: si no, un perfil amb kill switch es quedava posat en canviar de wifi.
public struct ProfileBase: Codable, Sendable, Equatable {
    public var upstream: String
    public var enabledLists: [String]
    public var killSwitch: Bool
    public var blockDoT: Bool

    public init(upstream: String, enabledLists: [String], killSwitch: Bool, blockDoT: Bool) {
        self.upstream = upstream
        self.enabledLists = enabledLists
        self.killSwitch = killSwitch
        self.blockDoT = blockDoT
    }
}

/// Un perfil de xarxa: què fem quan estem connectats a una xarxa concreta.
public struct Profile: Codable, Sendable, Identifiable {
    public var name: String
    public var ssid: String?          // si coincideix amb la wifi, s'activa sol
    public var upstream: String
    public var enabledLists: [String]
    public var killSwitch: Bool
    public var blockDoT: Bool

    public var id: String { name }

    public init(name: String, ssid: String? = nil, upstream: String = "quad9",
                enabledLists: [String] = Settings.builtinLists.keys.sorted(),
                killSwitch: Bool = false, blockDoT: Bool = true) {
        self.name = name
        self.ssid = ssid
        self.upstream = upstream
        self.enabledLists = enabledLists
        self.killSwitch = killSwitch
        self.blockDoT = blockDoT
    }
}

public struct Settings: Codable, Sendable {
    public var enabled: Bool
    public var upstream: String
    public var customDoH: String?
    /// Llista blanca en brut. Es manté per compatibilitat: qui mana és `rules`,
    /// que a més guarda data i motiu.
    public var allowlist: [String]
    /// Regles de l'usuari amb procedència (permetre o blocar un domini).
    public var rules: [Rule]
    /// Bloquejar de veritat o només observar.
    public var mode: DNSMode
    public var enabledLists: [String]
    public var port: UInt16
    public var apiPort: UInt16
    public var blockDoT: Bool
    public var redirectDNS: Bool
    public var stealDNS: Bool
    /// Deixa els servidors originals darrere de 127.0.0.1. Amb false el proxy
    /// és l'únic resolutor (més privat, i sense xarxa si el proxy cau).
    public var dnsFallback: Bool
    public var killSwitch: Bool
    /// Excepcions del mode estricte: adreces (o CIDR) del servidor de la VPN.
    /// Només s'edita a settings.json (root): una excepció mal posada obre un
    /// forat al kill switch.
    public var killSwitchAllow: [String]
    public var blockedEndpoints: [String]
    public var profiles: [Profile]
    public var activeProfile: String?
    public var autoProfiles: Bool
    /// Valors previs al primer perfil aplicat; nil si no n'hi ha cap.
    public var profileBase: ProfileBase?

    public init(enabled: Bool = true,
                upstream: String = "quad9",
                customDoH: String? = nil,
                allowlist: [String] = [],
                enabledLists: [String] = Settings.builtinLists.keys.sorted(),
                port: UInt16 = 53,
                apiPort: UInt16 = 8471,
                blockDoT: Bool = true,
                redirectDNS: Bool = false,
                stealDNS: Bool = true,
                dnsFallback: Bool = true,
                killSwitch: Bool = false,
                killSwitchAllow: [String] = [],
                blockedEndpoints: [String] = [],
                profiles: [Profile] = [],
                activeProfile: String? = nil,
                autoProfiles: Bool = false,
                profileBase: ProfileBase? = nil,
                rules: [Rule] = [],
                mode: DNSMode = .enforcing) {
        self.enabled = enabled
        self.upstream = upstream
        self.customDoH = customDoH
        self.allowlist = allowlist
        // si algú construeix Settings(allowlist:) les regles han de quadrar
        self.rules = rules.isEmpty && !allowlist.isEmpty
            ? allowlist.map { Rule(domain: $0, action: .allow, at: nil, note: "importada") }
            : rules
        self.mode = mode
        self.enabledLists = enabledLists
        self.port = port
        self.apiPort = apiPort
        self.blockDoT = blockDoT
        self.redirectDNS = redirectDNS
        self.stealDNS = stealDNS
        self.dnsFallback = dnsFallback
        self.killSwitch = killSwitch
        self.killSwitchAllow = killSwitchAllow
        self.blockedEndpoints = blockedEndpoints
        self.profiles = profiles
        self.activeProfile = activeProfile
        self.autoProfiles = autoProfiles
        self.profileBase = profileBase
    }

    /// Descodificació tolerant: un settings.json antic no ha de fer perdre
    /// la configuració sencera perquè li falta una clau nova.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        upstream = try c.decodeIfPresent(String.self, forKey: .upstream) ?? d.upstream
        customDoH = try c.decodeIfPresent(String.self, forKey: .customDoH)
        allowlist = try c.decodeIfPresent([String].self, forKey: .allowlist) ?? d.allowlist
        let decoded = try c.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        // un settings.json vell només té `allowlist`: el convertim en regles
        // amb data desconeguda, perquè la interficie pugui dir d'on surten
        rules = decoded.isEmpty && !allowlist.isEmpty
            ? allowlist.map { Rule(domain: $0, action: .allow, at: nil, note: "importada") }
            : decoded
        mode = (try c.decodeIfPresent(String.self, forKey: .mode)).flatMap(DNSMode.init(rawValue:)) ?? d.mode
        enabledLists = try c.decodeIfPresent([String].self, forKey: .enabledLists) ?? d.enabledLists
        port = try c.decodeIfPresent(UInt16.self, forKey: .port) ?? d.port
        apiPort = try c.decodeIfPresent(UInt16.self, forKey: .apiPort) ?? d.apiPort
        blockDoT = try c.decodeIfPresent(Bool.self, forKey: .blockDoT) ?? d.blockDoT
        redirectDNS = try c.decodeIfPresent(Bool.self, forKey: .redirectDNS) ?? d.redirectDNS
        stealDNS = try c.decodeIfPresent(Bool.self, forKey: .stealDNS) ?? d.stealDNS
        dnsFallback = try c.decodeIfPresent(Bool.self, forKey: .dnsFallback) ?? d.dnsFallback
        killSwitch = try c.decodeIfPresent(Bool.self, forKey: .killSwitch) ?? d.killSwitch
        killSwitchAllow = try c.decodeIfPresent([String].self, forKey: .killSwitchAllow) ?? d.killSwitchAllow
        blockedEndpoints = try c.decodeIfPresent([String].self, forKey: .blockedEndpoints) ?? d.blockedEndpoints
        profiles = try c.decodeIfPresent([Profile].self, forKey: .profiles) ?? d.profiles
        activeProfile = try c.decodeIfPresent(String.self, forKey: .activeProfile)
        autoProfiles = try c.decodeIfPresent(Bool.self, forKey: .autoProfiles) ?? d.autoProfiles
        profileBase = try c.decodeIfPresent(ProfileBase.self, forKey: .profileBase)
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

    /// Un servidor DoH propi ha de ser https amb host.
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

    public var dohHost: String { dohEndpoints.first?.host ?? "?" }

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

// MARK: - regles

extension Settings {
    public var allowRules: [Rule] { rules.filter { $0.action == .allow } }
    public var blockRules: [Rule] { rules.filter { $0.action == .block } }

    /// Afegeix o reemplaça una regla del mateix domini i acció. Retorna cert si
    /// ha canviat alguna cosa.
    @discardableResult
    public mutating func addRule(_ rule: Rule) -> Bool {
        if let i = rules.firstIndex(where: { $0.domain == rule.domain && $0.action == rule.action }) {
            guard rules[i].note != rule.note else { return false }
            rules[i] = rule
        } else {
            rules.append(rule)
        }
        syncAllowlist()
        return true
    }

    @discardableResult
    public mutating func removeRule(domain: String, action: Rule.Action) -> Bool {
        let before = rules.count
        rules.removeAll { $0.domain == domain && $0.action == action }
        guard rules.count != before else { return false }
        syncAllowlist()
        return true
    }

    /// La llista blanca en brut es deriva de les regles, però també admet
    /// entrades afegides per l'API vella (/api/allow): les unim sense duplicats.
    mutating func syncAllowlist() {
        var set = Set(rules.filter { $0.action == .allow }.map(\.domain))
        for d in allowlist where !set.contains(d) { set.insert(d) }
        allowlist = set.sorted()
    }
}

// MARK: - perfils

extension Settings {
    /// Aplica un perfil guardant els valors previs NOMÉS el primer cop: si dos
    /// perfils s'encadenen, la base ha de continuar sent la de l'usuari i no la
    /// del perfil anterior.
    public mutating func applyProfile(_ p: Profile) {
        if profileBase == nil {
            profileBase = ProfileBase(upstream: upstream, enabledLists: enabledLists,
                                      killSwitch: killSwitch, blockDoT: blockDoT)
        }
        upstream = p.upstream
        enabledLists = p.enabledLists
        killSwitch = p.killSwitch
        blockDoT = p.blockDoT
        activeProfile = p.name
    }

    /// Torna a la configuració que hi havia abans del primer perfil.
    /// Retorna true si hi havia un perfil aplicat.
    @discardableResult
    public mutating func revertProfile() -> Bool {
        let had = activeProfile != nil || profileBase != nil
        if let base = profileBase {
            upstream = base.upstream
            enabledLists = base.enabledLists
            killSwitch = base.killSwitch
            blockDoT = base.blockDoT
        }
        profileBase = nil
        activeProfile = nil
        return had
    }
}
