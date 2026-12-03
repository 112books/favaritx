import AppKit
import Foundation
import FavaritxCore

@MainActor
final class Model: ObservableObject {
    static let shared = Model()

    @Published var enabled = false
    @Published var reachable = false
    @Published var blocked = 0
    @Published var forwarded = 0
    @Published var cached = 0
    @Published var rules = 0
    @Published var upstream = ""
    @Published var dohHost = ""
    @Published var lists: [(name: String, count: Int)] = []
    @Published var pfHooked = true
    @Published var lastError: String?
    @Published var entries: [APIClient.Entry] = []
    @Published var busy = false
    @Published var filterBlockedOnly = false
    @Published var connections: [APIClient.Conn] = []
    @Published var browsers: [APIClient.BrowserStatus] = []
    @Published var profileNames: [(name: String, ssid: String?, kill: Bool)] = []
    @Published var activeProfile: String?
    @Published var killSwitch = false
    @Published var vpn: [String] = []
    @Published var tab = 0
    /// Llegenda dels tipus de registre oberta.
    @Published var showLegend = false
    @Published var lastAction: String?
    /// enforcing | monitor
    @Published var mode = "enforcing"
    @Published var blockedIPs: Set<String> = []
    private var tick = 0

    private var client: APIClient?
    private var task: Task<Void, Never>?
    private var apiPort: UInt16 = 8471

    var menuIcon: String {
        return (reachable && enabled) ? "light.beacon.max" : "light.beacon.min"
    }

    var statusText: String {
        if !reachable { return "Aturat" }
        return enabled ? "Protecció activa" : "Protecció pausada"
    }

    func start() {
        guard task == nil else { return }   // idempotent: no arrenquis dos cops
        let settings = Settings.load(FavaritxPaths.current)
        apiPort = settings.apiPort
        let token = FavaritxPaths.current.tokenValue()
        client = APIClient(port: apiPort, token: token)
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func refresh() async {
        guard let client else { return }
        if let s = await client.status() {
            reachable = true
            enabled = s.enabled
            blocked = s.counters["blocked"] ?? 0
            forwarded = s.counters["forwarded"] ?? 0
            cached = s.counters["cached"] ?? 0
            rules = s.rules
            upstream = s.upstream
            dohHost = s.upstream
            lists = s.lists
            pfHooked = s.pfHooked
            killSwitch = s.killSwitch
            mode = s.mode
            vpn = s.vpn
            lastError = s.lastError
        } else {
            reachable = false
        }
        entries = await client.recentQueries(limit: 200, outcome: filterBlockedOnly ? "blocked" : nil)
        tick += 1
        if tick % 3 == 0 {
            connections = await client.connections()
            let p = await client.profiles()
            profileNames = p.list
            activeProfile = p.active
        }
    }

    func setEnabled(_ on: Bool) async {
        busy = true
        _ = await client?.setEnabled(on)
        await refresh()
        busy = false
    }

    func reloadLists() async {
        busy = true
        _ = await client?.reloadLists()
        await refresh()
        busy = false
    }

    func updateLists() async {
        busy = true
        _ = await client?.updateLists()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        await refresh()
        busy = false
    }

    func allow(_ domain: String) async {
        _ = await client?.allow(domain)
        await refresh()
    }

    /// Bloqueja un domini des del registre, amb regla propia i el seu motiu.
    func block(_ domain: String) async {
        let ok = await client?.rule(domain: domain, action: "block", note: "bloquejat des del panell") ?? false
        lastAction = ok ? "Bloquejat \(domain)" : "No s'ha pogut blocar \(domain)"
        await refresh()
    }

    func setMode(_ value: String) async {
        busy = true
        _ = await client?.setMode(value)
        await refresh()
        busy = false
    }

    func loadBrowsers() async {
        browsers = await client?.browsers() ?? []
    }

    func blockEndpoint(_ ip: String) async {
        let ok = await client?.block(ip) ?? false
        if ok { blockedIPs.insert(ip) }
        lastAction = ok ? "Adreça \(ip) tallada" : "No s'ha pogut tallar \(ip)"
        await refresh()
    }

    func unblockEndpoint(_ ip: String) async {
        _ = await client?.unblock(ip)
        await refresh()
    }

    func terminate(pid: Int, name: String) async {
        let ok = await client?.kill(pid: pid) ?? false
        lastAction = ok ? "\"\(name)\" tancat" : "No s'ha pogut tancar \"\(name)\""
        try? await Task.sleep(nanoseconds: 700_000_000)
        await refresh()
    }

    func applyProfile(_ name: String) async {
        busy = true
        _ = await client?.applyProfile(name)
        await refresh()
        busy = false
    }

    /// Interfícies de túnel amb adreça: la prova que hi ha una VPN aixecada.
    var vpnLabel: String { vpn.isEmpty ? "cap VPN" : vpn.joined(separator: ", ") }

    /// Mode estricte amb confirmació: sense VPN és tallar-se la xarxa un mateix.
    func requestKillSwitch(_ on: Bool) async {
        if on {
            let alert = NSAlert()
            alert.messageText = "Activa el mode estricte?"
            alert.informativeText = """
            Mentre duri el mode estricte només surt trànsit pels túnels de VPN. \
            Sense cap VPN connectada et quedaràs sense internet i sense DNS.

            Ara mateix: \(vpnLabel).

            Si no detecto cap VPN durant 5 minuts, el desarmaré sol. També el \
            pots aturar sense el panell: sudo touch /usr/local/etc/favaritx/disable-killswitch
            """
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Activa'l")
            alert.addButton(withTitle: "Cancel·la")
            alert.icon = NSImage(named: NSImage.cautionName)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        await setKillSwitch(on)
    }

    func setKillSwitch(_ on: Bool) async {
        busy = true
        _ = await client?.setKillSwitch(on)
        await refresh()
        busy = false
    }

    func flushCache() async {
        _ = await client?.flushCache()
        await refresh()
    }
}
