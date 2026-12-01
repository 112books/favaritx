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
        #expect(!r.contains(" inet "))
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
