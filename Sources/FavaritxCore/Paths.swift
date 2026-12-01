import Foundation

public struct FavaritxPaths: Sendable {
    public let home: URL

    public init(home: URL) { self.home = home }

    public static var current: FavaritxPaths {
        if let h = ProcessInfo.processInfo.environment["FAVARITX_HOME"], !h.isEmpty {
            return FavaritxPaths(home: URL(fileURLWithPath: h))
        }
        return FavaritxPaths(home: URL(fileURLWithPath: "/usr/local/etc/favaritx"))
    }

    public var settings: URL   { home.appendingPathComponent("settings.json") }
    public var listsDir: URL   { home.appendingPathComponent("lists", isDirectory: true) }
    public var anchorRDR: URL    { home.appendingPathComponent("anchor-rdr.conf") }
    public var anchorFilter: URL { home.appendingPathComponent("anchor-filter.conf") }
    public var token: URL      { home.appendingPathComponent("api-token") }
    public var log: URL        { home.appendingPathComponent("favaritx.log") }

    public func ensureDirs() throws {
        let fm = FileManager.default
        for d in [home, listsDir] where !fm.fileExists(atPath: d.path) {
            try fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
    }

    public func tokenValue() -> String {
        if let t = try? String(contentsOf: token, encoding: .utf8) {
            let v = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { return v }
        }
        return ""
    }
}
