import Foundation
import Testing
@testable import FavaritxCore

@Suite struct BlocklistTests {
    @Test func normalizeFormats() {
        #expect(Blocklist.normalize("0.0.0.0 Ads.Example.com") == "ads.example.com")
        #expect(Blocklist.normalize("||tracker.net^") == "tracker.net")
        #expect(Blocklist.normalize("*.foo.org") == "foo.org")
        #expect(Blocklist.normalize("# comentari") == nil)
        #expect(Blocklist.normalize("! adblock") == nil)
        #expect(Blocklist.normalize("127.0.0.1 localhost") == nil)
        #expect(Blocklist.normalize("bad/path.com") == nil)
    }

    @Test func parseMatchesNormalize() {
        let sample = """
        # capçalera
        0.0.0.0 ads.example.com
        0.0.0.0\tTAB.Example.org  # comentari
        ||adblock.net^
        ! comentari adblock
           *.wild.io
        127.0.0.1 localhost
        plain.domain.cat\r
        bad/path.com
        x.y

        """
        var fast: Set<String> = []
        let n = Blocklist.parse(Data(sample.utf8), into: &fast)
        #expect(fast == reference(sample))
        #expect(fast.contains("plain.domain.cat"))
        #expect(n == fast.count)
    }

    /// Swift tracta "\r\n" com un sol Character: split("\n") no talla les
    /// línies CRLF i el carregador antic perdia gairebé tota la llista.
    @Test func crlfLists() {
        var set: Set<String> = []
        let n = Blocklist.parse(Data("0.0.0.0 a.com\r\n0.0.0.0 b.com\r\n".utf8), into: &set)
        #expect(set == ["a.com", "b.com"])
        #expect(n == 2)
    }

    /// Referència lenta: talla per escalars Unicode (no per Character) i aplica normalize.
    func reference(_ text: String) -> Set<String> {
        Set(text.unicodeScalars.split(separator: "\n").compactMap { Blocklist.normalize(String(String.UnicodeScalarView($0))) })
    }

    /// Compara amb les llistes reals si estan instal·lades.
    @Test func parseMatchesNormalizeOnInstalledLists() throws {
        let dir = "/usr/local/etc/favaritx/lists"
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        for f in files where f.hasSuffix(".txt") {
            let data = try Data(contentsOf: URL(fileURLWithPath: "\(dir)/\(f)"))
            var fast: Set<String> = []
            _ = Blocklist.parse(data, into: &fast)
            let slow = reference(String(decoding: data, as: UTF8.self))
            #expect(fast == slow, "\(f): \(fast.symmetricDifference(slow).prefix(5))")
        }
    }

    @Test func suffixMatchAndAllowlist() {
        let b = Blocklist()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let paths = FavaritxPaths(home: dir)
        try? paths.ensureDirs()
        try? "0.0.0.0 doubleclick.net\n".write(to: paths.listsDir.appendingPathComponent("t.txt"), atomically: true, encoding: .utf8)
        b.load(paths: paths, settings: Settings(allowlist: ["ok.doubleclick.net"], enabledLists: ["t"]))
        #expect(b.isBlocked("ads.doubleclick.net"))
        #expect(b.isBlocked("DOUBLECLICK.NET."))
        #expect(!b.isBlocked("ok.doubleclick.net"))
        #expect(!b.isBlocked("example.com"))
    }
}

@Suite struct SettingsTests {
    @Test func dohValidation() {
        #expect(Settings.validDoH("https://dns.example/dns-query") != nil)
        #expect(Settings.validDoH("http://dns.example/dns-query") == nil)
        #expect(Settings.validDoH("https:///nohost") == nil)
        var s = Settings(upstream: "custom", customDoH: "http://evil.example/dns")
        #expect(s.dohEndpoints.first?.host == "dns.quad9.net")
        s.customDoH = "https://dns.mine.example/q"
        #expect(s.dohEndpoints.first?.host == "dns.mine.example")
    }

    @Test func defaults() {
        let s = Settings()
        #expect(s.redirectDNS == false)
        #expect(s.blockDoT)
    }
}

@Suite struct PFTests {
    @Test func dotBlockCoversIPv6() {
        let r = PF.rulesFilter(settings: Settings())
        #expect(r.contains("block drop out quick proto tcp from any to any port 853"))
        #expect(r.contains("block drop out quick proto udp from any to any port 853"))
        // Les regles del 853 no han de portar "inet": han de cobrir IPv4 i IPv6.
        // (La resta del ruleset sí que en porta: la taula d'endpoints és inet.)
        for line in r.split(separator: "\n") where line.contains("port 853") {
            #expect(!line.contains(" inet "), "\(line)")
        }
    }

    /// El kill switch ha de deixar sortir els túnels. Si els bloqueja (com
    /// feia abans), la VPN no pot ni aixecar-se i el Mac queda sense xarxa.
    @Test func killSwitchOpensTheTunnel() throws {
        var s = Settings()
        s.killSwitch = true
        let r = PF.rulesFilter(settings: s)

        #expect(r.contains("pass out quick on { utun* ipsec* ppp* } all"))
        #expect(r.contains("block drop out quick all"))
        // DHCP i IPv6: sense això el Mac perd l'adreça i no torna la xarxa
        #expect(r.contains("proto udp from any port 68 to any port 67"))
        #expect(r.contains("inet6 proto icmp6 all"))
        // IPsec: el trànsit del túnel viatja per la interfície física
        #expect(r.contains("proto esp all"))
        #expect(r.contains("port { 500, 4500 }"))

        // els pass han d'anar ABANS del block (tots són quick)
        let pass = try #require(r.range(of: "pass out quick on { utun*"))
        let block = try #require(r.range(of: "block drop out quick all"))
        #expect(pass.lowerBound < block.lowerBound)
    }

    /// Fora del mode estricte no hi ha cap "block all": pf deixa passar el que
    /// no encaixa amb cap regla, i afegir passes per port 80/443 trencaria el
    /// kill switch quan estigués activat.
    @Test func normalModeHasNoCatchAllBlock() {
        let r = PF.rulesFilter(settings: Settings())
        #expect(!r.contains("block drop out quick all"))
        #expect(r.contains("pass out quick on lo0 all"))
    }

    @Test func allowEntriesAreValidated() {
        #expect(PF.parseAllowTarget("203.0.113.5")?.port == nil)
        #expect(PF.parseAllowTarget("203.0.113.5:51820")?.port == "51820")
        #expect(PF.parseAllowTarget(" 198.51.100.0/24 ")?.host == "198.51.100.0/24")
        #expect(PF.parseAllowTarget("2001:db8::1")?.isIPv6 == true)
        #expect(PF.parseAllowTarget("2001:db8::/32") != nil)
        // res que no sigui una adreça
        #expect(PF.parseAllowTarget("") == nil)
        #expect(PF.parseAllowTarget("brossa") == nil)
        #expect(PF.parseAllowTarget("203.0.113.5:0") == nil)
        #expect(PF.parseAllowTarget("203.0.113.5:70000") == nil)
        #expect(PF.parseAllowTarget("999.1.1.1") == nil)
        #expect(PF.parseAllowTarget("10.0.0.0/33") == nil)
        #expect(PF.parseAllowTarget("1.2.3.4\nblock all") == nil)
        #expect(PF.parseAllowTarget("1.2.3.4 pass all") == nil)
    }

    @Test func allowEntriesEndUpInRules() {
        var s = Settings()
        s.killSwitch = true
        s.killSwitchAllow = ["203.0.113.5:51820", "2001:db8::1", "brossa"]
        let r = PF.rulesFilter(settings: s)
        #expect(r.contains("to 203.0.113.5 port 51820"))
        #expect(r.contains("to 2001:db8::1"))
        #expect(!r.contains("brossa"))
    }

    /// El que generem ha de ser pf vàlid de veritat, no només "semblar-ho".
    /// `pfctl -n` valida sintaxi sense necessitat de root.
    @Test func generatedRulesParseInPfctl() throws {
        for killSwitch in [false, true] {
            var s = Settings()
            s.redirectDNS = true
            s.killSwitch = killSwitch
            s.killSwitchAllow = ["203.0.113.5:51820", "2001:db8::/32"]
            let bodies: [(String, String)] = [
                ("rdr", PF.rulesRDR(settings: s, localPort: 5399)),
                ("filter", PF.rulesFilter(settings: s)),
            ]
            for (name, body) in bodies {
                let f = FileManager.default.temporaryDirectory
                    .appendingPathComponent("favaritx-pf-\(name)-\(UUID().uuidString).conf")
                try body.write(to: f, atomically: true, encoding: .utf8)
                defer { try? FileManager.default.removeItem(at: f) }
                let r = PF.run("/sbin/pfctl", ["-n", "-f", f.path])
                #expect(r.ok, "\(name) (killSwitch=\(killSwitch)): \(r.output)")
            }
        }
    }
}

@Suite struct DoHBootstrapTests {
    /// Consulta DNS en brut (una sola pregunta).
    func query(_ name: String, qtype: UInt16) -> [UInt8] {
        var b: [UInt8] = [0xAB, 0xCD, 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]
        for label in name.split(separator: ".") {
            b.append(UInt8(label.utf8.count))
            b += Array(label.utf8)
        }
        b.append(0)
        b += [UInt8(qtype >> 8), UInt8(qtype & 0xFF), 0, 1]
        return b
    }

    func ancount(_ b: [UInt8]) -> Int { Int((UInt16(b[6]) << 8) | UInt16(b[7])) }

    /// El DNS del sistema apunta a nosaltres: si el Resolver no respongués ell
    /// mateix pel host del DoH, la resolució entraria en bucle i el Mac es
    /// quedaria sense xarxa. Aquí ho comprovem sense tocar la xarxa.
    @Test func answersOwnDoHHost() async throws {
        let doh = DoHClient(endpoints: [URL(string: "https://dns.quad9.net/dns-query")!])
        let r = Resolver(blocklist: Blocklist(), cache: DNSCache(), doh: doh,
                         log: QueryLog(), enabled: true)

        let a = try #require(await r.handle(query: query("dns.quad9.net", qtype: 1), client: "test"))
        #expect(ancount(a) >= 1)
        #expect(DNSWire.parseQuestion(a)?.name == "dns.quad9.net")
        #expect(a[2] & 0x80 != 0)          // QR = resposta
        #expect(a[3] & 0x0F == 0)          // rcode NOERROR

        let aaaa = try #require(await r.handle(query: query("dns.quad9.net", qtype: 28), client: "test"))
        #expect(ancount(aaaa) >= 1)
    }

    /// Només el host del DoH va pel camí de bootstrap.
    @Test func onlyOwnEndpointIsSpecial() {
        let doh = DoHClient(endpoints: [URL(string: "https://dns.quad9.net/dns-query")!])
        #expect(doh.isOwnEndpoint("dns.quad9.net"))
        #expect(doh.isOwnEndpoint("DNS.Quad9.NET"))
        #expect(!doh.isOwnEndpoint("example.com"))
        #expect(!doh.addresses(forHost: "dns.quad9.net").isEmpty)
    }

    @Test func addressResponseShape() {
        let q = query("dns.quad9.net", qtype: 1)
        let end = DNSWire.parseQuestion(q)!.endOffset
        let resp = DNSWire.addressResponse(query: q, questionEnd: end,
                                           ipv4: ["9.9.9.9"], ipv6: [])
        #expect(ancount(resp) == 1)
        // després de la pregunta: nom (punter), tipus A, classe IN, TTL, RDLENGTH
        let rec = Array(resp[end..<end + 16])
        #expect(rec[0] == 0xC0 && rec[1] == 0x0C)
        #expect(rec[2] == 0x00 && rec[3] == 0x01)
        #expect(rec[10] == 0x00 && rec[11] == 0x04)
        #expect(Array(rec[12..<16]) == [9, 9, 9, 9])
        // una adreça no vàlida no genera cap registre
        let bad = DNSWire.addressResponse(query: q, questionEnd: end, ipv4: ["brossa"], ipv6: [])
        #expect(ancount(bad) == 0)
    }
}

@Suite struct DNSWireTests {
    // consulta A per example.com, id 0x1234, RD
    let q: [UInt8] = [0x12,0x34, 0x01,0x00, 0,1, 0,0, 0,0, 0,0,
                      7] + Array("example".utf8) + [3] + Array("com".utf8) + [0, 0,1, 0,1]

    @Test func parsesQuestion() {
        let m = DNSWire.header(q)
        #expect(m?.id == 0x1234)
        #expect(m?.question?.name == "example.com")
        #expect(m?.question?.qtype == 1)
    }

    @Test func nxdomain() {
        let r = DNSWire.errorResponse(query: q, questionEnd: DNSWire.parseQuestion(q)!.endOffset, rcode: 3)
        #expect(r[3] & 0x0F == 3)
        #expect(DNSWire.qr((UInt16(r[2]) << 8) | UInt16(r[3])))
    }

    @Test func pointerLoopRejected() {
        var bad: [UInt8] = [0,0, 0,0, 0,1, 0,0, 0,0, 0,0]
        bad += [0xC0, 12]   // punter a si mateix
        #expect(DNSWire.parseQuestion(bad) == nil)
    }
}

@Suite struct APIHardeningTests {
    /// El token de l'API el llegeix qualsevol usuari del grup staff i el dimoni
    /// corre com a root: /api/kill no pot matar res que no sigui de l'usuari de
    /// la sessió gràfica. Abans era un kill d'arrel a l'abast de tothom.
    @Test func killPolicyProtectsRootAndOtherUsers() {
        #expect(KillPolicy.mayKill(pid: 4242, consoleUID: 501, ownerUID: 501))
        #expect(!KillPolicy.mayKill(pid: 4242, consoleUID: 501, ownerUID: 0))    // root
        #expect(!KillPolicy.mayKill(pid: 4242, consoleUID: 501, ownerUID: 502))  // altre usuari
        #expect(!KillPolicy.mayKill(pid: 4242, consoleUID: 501, ownerUID: nil))  // ja no hi és
        #expect(!KillPolicy.mayKill(pid: 1, consoleUID: 501, ownerUID: 501))     // launchd
        #expect(!KillPolicy.mayKill(pid: 0, consoleUID: 0, ownerUID: 0))         // kernel
        #expect(!KillPolicy.mayKill(pid: -7, consoleUID: 501, ownerUID: 501))
        #expect(!KillPolicy.mayKill(pid: 4242, consoleUID: 0, ownerUID: 0))      // sense sessió
    }

    @Test func ownerUIDOfThisProcess() throws {
        let uid = try #require(RunningApps.ownerUID(of: getpid()))
        #expect(uid == getuid())
        #expect(RunningApps.ownerUID(of: 0) == nil)
        #expect(RunningApps.ownerUID(of: -1) == nil)
    }

    /// Les adreces del panell acaben dins un fitxer que llegeix pfctl: si hi
    /// entra una línia que no és cap adreça, la taula queda mal formada i el
    /// bloqueig d'endpoints deixa de funcionar en silenci.
    @Test func blockedEndpointsAreValidated() {
        let good = ["203.0.113.5", "198.51.100.0/24", "2001:db8::1"]
        let bad = ["", "   ", "a b", "hola", "1.2.3.4; drop", "300.1.1.1",
                   "1.2.3.4/33", "::gg", "203.0.113.5 port", "<favaritx_blocked>"]
        #expect(PF.validBlocked(good) == good)
        #expect(PF.validBlocked(bad).isEmpty)
        #expect(PF.validBlocked(good + bad) == good)
        #expect(PF.validBlocked(good + good) == good)   // sense duplicats
    }
}

@Suite struct ProfileRevertTests {
    /// Un perfil que no tornava enrere deixava el kill switch posat en canviar
    /// de wifi: el mode estricte es quedava a una xarxa on no tocava.
    @Test func applyingAndRevertingRestoresTheOriginalSettings() {
        var s = Settings()
        s.upstream = "quad9"
        s.killSwitch = false

        let work = Profile(name: "feina", ssid: "Oficina", upstream: "mullvad",
                           enabledLists: ["stevenblack"], killSwitch: true, blockDoT: false)
        s.applyProfile(work)
        #expect(s.upstream == "mullvad")
        #expect(s.killSwitch)
        #expect(!s.blockDoT)
        #expect(s.activeProfile == "feina")
        #expect(s.profileBase?.upstream == "quad9")

        // un segon perfil no ha de sobreescriure la base de l'usuari
        s.applyProfile(Profile(name: "casa", ssid: "Casa", upstream: "cloudflare"))
        #expect(s.upstream == "cloudflare")
        #expect(s.profileBase?.upstream == "quad9")

        let reverted = s.revertProfile()   // mutating: no pot anar dins #expect
        #expect(reverted)
        #expect(s.upstream == "quad9")
        #expect(!s.killSwitch)
        #expect(s.blockDoT)
        #expect(s.activeProfile == nil)
        #expect(s.profileBase == nil)
    }

    @Test func revertingWithoutAProfileChangesNothing() {
        var s = Settings()
        s.upstream = "adguard"
        let reverted = s.revertProfile()
        #expect(!reverted)
        #expect(s.upstream == "adguard")
        #expect(s.activeProfile == nil)
    }

    /// Un settings.json antic no té profileBase i no ha de petar.
    @Test func oldSettingsDecodeWithProfiles() throws {
        let json = #"{"upstream":"quad9","activeProfile":"feina","profiles":[]}"#
        let s = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        #expect(s.activeProfile == "feina")
        #expect(s.profileBase == nil)
        #expect(s.autoProfiles == false)
    }
}

@Suite struct WiFiTests {
    @Test func parsesSsid() {
        let out = """
        SSID : Oficina
            BSSID : 00:11:22:33:44:55
        """
        #expect(WiFi.ssid(fromSummary: out) == "Oficina")
        // macOS amaga l'SSID sense permís de localització
        #expect(WiFi.ssid(fromSummary: "SSID : <redacted>") == nil)
        #expect(WiFi.ssid(fromSummary: "res a veure") == nil)
    }
}

@Suite struct DNSServersTests {
    @Test func proxyFirst() {
        #expect(DNSConfig.pointsToLocal(["127.0.0.1"]))
        #expect(DNSConfig.pointsToLocal(["127.0.0.1", "8.8.8.8"]))
        #expect(!DNSConfig.pointsToLocal(["8.8.8.8", "127.0.0.1"]))
        #expect(!DNSConfig.pointsToLocal([]))
    }

    @Test func serversToSet() {
        // mode privat: només el proxy, cap servidor darrere
        #expect(DNSConfig.serversToSet(current: ["8.8.8.8"], original: ["1.1.1.1"],
                                       keepFallback: false) == ["127.0.0.1"])
        // reserva: el proxy davant i els originals que ja hi eren
        #expect(DNSConfig.serversToSet(current: ["127.0.0.1", "8.8.8.8"], original: [],
                                       keepFallback: true) == ["127.0.0.1", "8.8.8.8"])
        // reserva quan una instal·lació anterior havia tret els originals
        #expect(DNSConfig.serversToSet(current: ["127.0.0.1"], original: ["8.8.8.8", "8.8.4.4"],
                                       keepFallback: true) == ["127.0.0.1", "8.8.8.8", "8.8.4.4"])
        // servei sense cap servidor
        #expect(DNSConfig.serversToSet(current: [], original: [], keepFallback: true) == ["127.0.0.1"])
        #expect(DNSConfig.serversToSet(current: [], original: [], keepFallback: false) == ["127.0.0.1"])
    }
}

@Suite struct VPNServiceTests {
    /// Format real de `scutil --nc list` (camps separats per tabuladors).
    let list = """
    Available network connection services in the current set (*=enabled):
    * (Connected)    	5C9E0B1A-1111-2222-3333-444455556666	Oficina	[VPN:IKEv2]
      (Disconnected) 	5C9E0B1A-1111-2222-3333-444455556667	Casa	[VPN:IKEv2]
    * (Connected)    	5C9E0B1A-1111-2222-3333-444455556668	La meva VPN	[PPP:L2TP]
    """

    @Test func parsesConnectedServices() {
        #expect(VPNService.connected(from: list) == ["Oficina", "La meva VPN"])
    }

    @Test func noServices() {
        let header = "Available network connection services in the current set (*=enabled):"
        #expect(VPNService.connected(from: header).isEmpty)
        #expect(VPNService.connected(from: "").isEmpty)
    }

    /// El cas que ens va mossegar: Private Relay aixeca un utun, però no és una
    /// VPN de l'usuari. Si comptés com a tal, el mode estricte no es desarmaria
    /// mai i el que quedaria permès seria el túnel d'Apple.
    @Test func privateRelayIsNotAVPN() {
        #expect(!VPNPolicy.vpnUp(services: [], tunnels: ["utun3"]))
        #expect(VPNPolicy.vpnUp(services: ["Oficina"], tunnels: ["utun4"]))
        // si no ho hem pogut consultar, val el senyal antic dels túnels
        #expect(VPNPolicy.vpnUp(services: nil, tunnels: ["utun3"]))
        #expect(!VPNPolicy.vpnUp(services: nil, tunnels: []))
    }
}

@Suite struct RecordTypeTests {
    @Test func namesAndCodes() {
        #expect(RecordType.name(1) == "A")
        #expect(RecordType.name(28) == "AAAA")
        #expect(RecordType.name(65) == "HTTPS")
        #expect(RecordType.name(64) == "SVCB")
        #expect(RecordType.name(257) == "CAA")
        #expect(RecordType.name(1234) == "T1234")
        // la funció que fa servir el registre i la llegenda no poden divergir
        #expect(qtypeName(15) == "MX")
        #expect(qtypeName(65) == RecordType.name(65))
    }

    /// La llegenda s'ha de poder llegir sencera: cap nom ni resum buit i cap
    /// codi repetit, o la interficie ensenyaria dues vegades la mateixa cosa.
    @Test func legendIsComplete() {
        #expect(RecordType.all.count >= 15)
        #expect(Set(RecordType.all.map(\.code)).count == RecordType.all.count)
        for t in RecordType.all {
            #expect(!t.name.isEmpty)
            #expect(!t.summary.isEmpty)
            #expect(RecordType.name(t.code) == t.name)
            #expect(RecordType.info(t.code) == t)
        }
    }
}

@Suite struct MonitorAndRulesTests {
    /// Enforcing bloqueja; monitor només ho apunta. Amb la protecció parada, res.
    @Test func blockDecision() {
        #expect(BlockDecision.decide(enabled: true, mode: .enforcing, blocked: true) == .block)
        #expect(BlockDecision.decide(enabled: true, mode: .monitor, blocked: true) == .observe)
        #expect(BlockDecision.decide(enabled: true, mode: .enforcing, blocked: false) == .forward)
        #expect(BlockDecision.decide(enabled: true, mode: .monitor, blocked: false) == .forward)
        #expect(BlockDecision.decide(enabled: false, mode: .enforcing, blocked: true) == .forward)
        #expect(BlockDecision.decide(enabled: false, mode: .monitor, blocked: true) == .forward)
    }

    @Test func settingsDecodeMode() throws {
        let on = try JSONDecoder().decode(Settings.self, from: Data(#"{"mode":"monitor"}"#.utf8))
        #expect(on.mode == .monitor)
        // un valor desconegut no ha de fer perdre la configuració
        let bad = try JSONDecoder().decode(Settings.self, from: Data(#"{"mode":"observant"}"#.utf8))
        #expect(bad.mode == .enforcing)
    }

    /// Un settings.json vell només té `allowlist`: s'ha de convertir en regles
    /// amb data desconeguda, no perdre's.
    @Test func legacyAllowlistBecomesRules() throws {
        let json = #"{"allowlist":["example.com","ads.example.org"]}"#
        let s = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        #expect(s.rules.count == 2)
        #expect(s.allowRules.map(\.domain).sorted() == ["ads.example.org", "example.com"])
        #expect(s.rules.allSatisfy { $0.at == nil })
    }

    /// El que es desa s'ha de poder tornar a llegir: si no, una regla es perd
    /// en el primer reinici del motor.
    @Test func settingsRoundTripKeepsRulesAndMode() throws {
        var s = Settings()
        s.mode = .monitor
        _ = s.addRule(Rule(domain: "example.com", action: .allow,
                           at: Date(timeIntervalSince1970: 1_000), note: "prova"))
        _ = s.addRule(Rule(domain: "spy.net", action: .block))

        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(Settings.self, from: data)
        #expect(back.mode == .monitor)
        #expect(back.rules.count == 2)
        #expect(back.rules.first { $0.domain == "example.com" }?.note == "prova")
        #expect(back.blockRules.map(\.domain) == ["spy.net"])
        #expect(back.allowlist.contains("example.com"))
    }

    @Test func addingRulesKeepsThemUnique() {
        var s = Settings()
        let first = s.addRule(Rule(domain: "example.com", action: .allow))
        let again = s.addRule(Rule(domain: "example.com", action: .allow))
        let block = s.addRule(Rule(domain: "tracker.net", action: .block))
        #expect(first)
        #expect(!again)
        #expect(block)
        #expect(s.allowlist == ["example.com"])
        #expect(s.blockRules.map(\.domain) == ["tracker.net"])

        let removed = s.removeRule(domain: "tracker.net", action: .block)
        let removedAgain = s.removeRule(domain: "tracker.net", action: .block)
        #expect(removed)
        #expect(!removedAgain)
        #expect(s.blockRules.isEmpty)
        #expect(s.rules.count == 1)
    }

    /// Les regles `block` de l'usuari també han de caure pels subdominis, i la
    /// llista blanca ha de manar per sobre.
    @Test func userBlocksMatchSubdomains() {
        let bl = Blocklist()
        bl.setUserBlocks(["tracker.net"])
        #expect(bl.isBlocked("tracker.net"))
        #expect(bl.isBlocked("ads.tracker.net"))
        #expect(!bl.isBlocked("notracker.net"))

        bl.setAllowlist(["ads.tracker.net"])
        #expect(!bl.isBlocked("ads.tracker.net"))
        #expect(bl.isBlocked("altre.tracker.net"))
    }

    @Test func logMarksNewDomainsAndCountsWouldBlock() {
        let log = QueryLog(capacity: 10)
        log.add(domain: "a.com", qtype: 1, outcome: "forwarded", client: "t")
        log.add(domain: "a.com", qtype: 28, outcome: "cached", client: "t")
        log.add(domain: "b.com", qtype: 1, outcome: "would_block", client: "t")

        let e = log.recent(limit: 10)
        #expect(e.count == 3)
        #expect(e[0].domain == "b.com")      // el més recent primer
        #expect(e[0].isNew)
        #expect(e[1].domain == "a.com")
        #expect(!e[1].isNew)
        #expect(e[2].isNew)
        #expect(log.counters()["would_block"] == 1)
        #expect(log.counters()["blocked"] == 0)
        #expect(e[0].json["new"] as? Bool == true)
    }
}
