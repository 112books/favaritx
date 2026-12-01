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
            lastError = s.lastError
        } else {
            reachable = false
        }
        entries = await client.recentQueries(limit: 200, outcome: filterBlockedOnly ? "blocked" : nil)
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

    func flushCache() async {
        _ = await client?.flushCache()
        await refresh()
    }
}
