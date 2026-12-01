import Foundation

/// Detecta si els navegadors porten el seu propi DNS-over-HTTPS activat.
/// Si el porten, es salten el filtre de Favàritx.
///
/// macOS protegeix les carpetes de dades de les apps: sense Accés Total al
/// Disc no es poden llegir les preferències. Per això sempre informem també
/// de quins navegadors estan oberts, encara que no en puguem llegir res.
public enum BrowserAudit {
    public struct Finding: Sendable {
        public let browser: String
        public let mode: String      // off | automatic | secure | unknown
        public let detail: String
        public let bypassing: Bool
        public let running: Bool
        public let readable: Bool

        public var json: [String: Any] {
            ["browser": browser, "mode": mode, "detail": detail,
             "bypassing": bypassing, "running": running, "readable": readable]
        }
    }

    static func userHomes() -> [URL] {
        let base = URL(fileURLWithPath: "/Users")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/Users") else { return [] }
        return names.filter { !$0.hasPrefix(".") && $0 != "Shared" && $0 != "Guest" }
            .map { base.appendingPathComponent($0) }
    }

    public static func run() -> [Finding] {
        let running = RunningApps.runningBrowsers()
        var byName: [String: Finding] = [:]

        for home in userHomes() {
            for f in firefox(home) + chromium(home, dir: "Google/Chrome", name: "Chrome")
                       + chromium(home, dir: "BraveSoftware/Brave-Browser", name: "Brave")
                       + chromium(home, dir: "Microsoft Edge", name: "Edge") {
                byName[f.browser] = f
            }
        }

        // Safari no té DoH propi: sempre fa servir el resolutor del sistema.
        byName["Safari"] = Finding(browser: "Safari", mode: "off",
                                   detail: "Fa servir el DNS del sistema", bypassing: false,
                                   running: running["Safari"] != nil, readable: true)

        for (name, _) in running {
            if byName[name] == nil {
                byName[name] = Finding(browser: name, mode: "unknown",
                                       detail: "Obert, però no puc llegir la seva configuració",
                                       bypassing: false, running: true, readable: false)
            }
        }

        // només els navegadors oberts o amb dades llegides
        var out = byName.values.filter { $0.running || $0.readable }
        for i in out.indices {
            let r = running[out[i].browser] != nil
            out[i] = Finding(browser: out[i].browser, mode: out[i].mode,
                             detail: out[i].detail, bypassing: out[i].bypassing,
                             running: r, readable: out[i].readable)
        }
        return out.sorted {
            if $0.bypassing != $1.bypassing { return $0.bypassing }
            if $0.running != $1.running { return $0.running }
            return $0.browser < $1.browser
        }
    }

    static func firefox(_ home: URL) -> [Finding] {
        let base = home.appendingPathComponent("Library/Application Support/Firefox/Profiles")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil),
              !dirs.isEmpty else { return [] }
        var mode = "off", uri = "", read = false
        for d in dirs {
            let prefs = d.appendingPathComponent("prefs.js")
            guard let text = try? String(contentsOf: prefs, encoding: .utf8) else { continue }
            read = true
            for line in text.split(separator: "\n") where line.hasPrefix("user_pref(\"network.trr.") {
                if line.contains("network.trr.mode") {
                    if line.contains(", 3)") { mode = "secure" }
                    else if line.contains(", 2)") { mode = "automatic" }
                    else { mode = "off" }
                }
                if line.contains("network.trr.uri"), let q = line.firstIndex(of: "\""),
                   let q2 = line.lastIndex(of: "\""), q < q2 {
                    uri = String(line[line.index(after: q)..<q2])
                }
            }
        }
        guard read else { return [] }
        let detail = uri.isEmpty ? "mode \(mode)" : "mode \(mode) · \(uri)"
        return [Finding(browser: "Firefox", mode: mode, detail: detail,
                        bypassing: mode == "secure" || mode == "automatic",
                        running: false, readable: true)]
    }

    static func chromium(_ home: URL, dir: String, name: String) -> [Finding] {
        let base = home.appendingPathComponent("Library/Application Support/\(dir)")
        guard let profiles = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil),
              !profiles.isEmpty else { return [] }
        var mode = "off", detail = "", read = false
        for p in profiles {
            let prefsURL = p.appendingPathComponent("Preferences")
            guard let data = try? Data(contentsOf: prefsURL),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            read = true
            if let dns = obj["dns_over_https"] as? [String: Any], let m = dns["mode"] as? String {
                mode = m
                if let t = dns["templates"] as? String { detail = t }
            } else { mode = "off" }
        }
        guard read else { return [] }
        return [Finding(browser: name, mode: mode,
                        detail: detail.isEmpty ? "mode \(mode)" : "mode \(mode) · \(detail)",
                        bypassing: mode == "secure", running: false, readable: true)]
    }
}
