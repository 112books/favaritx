import Foundation

/// Processos en marxa, amb el camí de l'executable.
///
/// Serveix per detectar navegadors oberts encara que no tinguem permís per
/// llegir la seva configuració (macOS protegeix les carpetes de dades).
public enum RunningApps {
    public struct Proc: Sendable {
        public let pid: Int32
        public let path: String
        public let name: String
    }

    public static func all() -> [Proc] {
        var count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }

        var out: [Proc] = []
        for i in 0..<Int(count) {
            let pid = pids[i]
            guard pid > 0 else { continue }
            var buf = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { continue }
            let path = String(cString: buf)
            let name = (path as NSString).lastPathComponent
            out.append(Proc(pid: pid, path: path, name: name))
        }
        return out
    }

    /// Noms comercials dels navegadors que sabem reconèixer.
    public static let knownBrowsers: [(name: String, match: String)] = [
        ("Safari", "safari.app/"),
        ("Chrome", "google chrome.app/"),
        ("Brave", "brave browser.app/"),
        ("Firefox", "firefox.app/"),
        ("Edge", "microsoft edge.app/"),
    ]

    /// Navegadors oberts: nom -> primer procés trobat.
    public static func runningBrowsers() -> [String: String] {
        var found: [String: String] = [:]
        for p in all() {
            let lower = p.path.lowercased()
            for b in knownBrowsers where lower.contains(b.match) {
                if found[b.name] == nil { found[b.name] = p.path }
            }
        }
        return found
    }

    /// UID propietari d'un pid; nil si no existeix o no el podem consultar.
    public static func ownerUID(of pid: Int32) -> uid_t? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let n = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard n == size else { return nil }
        return info.pbi_uid
    }

    /// UID de l'usuari amb la sessió gràfica: /dev/console és seu.
    /// Sense sessió (només SSH) no hi ha panell, així que no val la pena
    /// endevinar-lo: es retorna nil i qui cridi decideix.
    public static func consoleUID() -> uid_t? {
        let out = PF.run("/usr/bin/stat", ["-f", "%u", "/dev/console"]).output
        guard let n = Int(out.trimmingCharacters(in: .whitespacesAndNewlines)), n > 0 else { return nil }
        return uid_t(n)
    }
}
