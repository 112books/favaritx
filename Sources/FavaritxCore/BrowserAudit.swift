import Foundation

/// Detecta si els navegadors porten el seu propi DNS-over-HTTPS activat.
/// Si el porten, es salten el filtre de Favàritx: la consulta no passa
/// pel proxy local.
public enum BrowserAudit {
    public struct Finding: Sendable {
        public let browser: String
        public let mode: String      // off | automatic | secure | unknown
        public let detail: String
        public let bypassing: Bool

        public var json: [String: Any] {
            ["browser": browser, "mode": mode, "detail": detail, "bypassing": bypassing]
        }
    }

    static func userHomes() -> [URL] {
        let base = URL(fileURLWithPath: "/Users")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/Users") else { return [] }
        return names.filter { !$0.hasPrefix(".") && $0 != "Shared" && $0 != "Guest" }
            .map { base.appendingPathComponent($0) }
    }

    public static func run() -> [Finding] {
        var out: [Finding] = []
        for home in userHomes() {
            out.append(contentsOf: firefox(home))
            out.append(contentsOf: chromium(home, dir: "Google/Chrome", name: "Chrome"))
            out.append(contentsOf: chromium(home, dir: "BraveSoftware/Brave-Browser", name: "Brave"))
            out.append(contentsOf: chromium(home, dir: "Microsoft Edge", name: "Edge"))
        }
        // un sol navegador per nom: ens quedem amb el pitjor cas
        var worst: [String: Finding] = [:]
        for f in out {
            if let prev = worst[f.browser] {
                if f.bypassing && !prev.bypassing { worst[f.browser] = f }
            } else {
                worst[f.browser] = f
            }
        }
        return worst.values.sorted { $0.browser < $1.browser }
    }

    static func firefox(_ home: URL) -> [Finding] {
        let base = home.appendingPathComponent("Library/Application Support/Firefox/Profiles")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) else {
            return []
        }
        var mode = "off"
        var uri = ""
        for d in dirs {
            let prefs = d.appendingPathComponent("prefs.js")
            guard let text = try? String(contentsOf: prefs, encoding: .utf8) else { continue }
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
        let detail = uri.isEmpty ? "mode \(mode)" : "mode \(mode) · \(uri)"
        return [Finding(browser: "Firefox", mode: mode, detail: detail,
                        bypassing: mode == "secure" || mode == "automatic")]
    }

    static func chromium(_ home: URL, dir: String, name: String) -> [Finding] {
        let base = home.appendingPathComponent("Library/Application Support/\(dir)")
        guard let profiles = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil),
              !profiles.isEmpty else { return [] }
        var mode = "unknown"
        var detail = ""
        for p in profiles {
            let prefsURL = p.appendingPathComponent("Preferences")
            guard let data = try? Data(contentsOf: prefsURL),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let dns = obj["dns_over_https"] as? [String: Any], let m = dns["mode"] as? String {
                mode = m
                if let t = dns["templates"] as? String { detail = t }
            } else {
                mode = "off"
            }
        }
        return [Finding(browser: name, mode: mode,
                        detail: detail.isEmpty ? "mode \(mode)" : "mode \(mode) · \(detail)",
                        bypassing: mode == "secure")]
    }
}
