import Foundation

public final class Log: @unchecked Sendable {
    public static let shared = Log()
    private let lock = NSLock()
    private var url: URL?
    private let fmt: DateFormatter

    private init() {
        fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
    }

    public func setFile(_ u: URL) { lock.lock(); url = u; lock.unlock() }

    public func info(_ msg: String)  { write("INFO", msg) }
    public func warn(_ msg: String)  { write("WARN", msg) }
    public func error(_ msg: String) { write("ERROR", msg) }

    /// Mida a partir de la qual el fitxer es rota a `.1` (només se'n guarda un).
    public static let maxBytes: UInt64 = 5 * 1024 * 1024

    private func write(_ level: String, _ msg: String) {
        lock.lock()
        defer { lock.unlock() }
        let line = "[\(fmt.string(from: Date()))] \(level) \(msg)\n"
        // Sota launchd stderr va a /var/log i cada línia quedava escrita dues
        // vegades; només la repetim a stderr si és un terminal (mode --dev).
        if url == nil || isatty(STDERR_FILENO) != 0 {
            FileHandle.standardError.write(Data(line.utf8))
        }
        guard let u = url else { return }
        rotateIfNeeded(u)
        if let fh = try? FileHandle(forWritingTo: u) {
            fh.seekToEndOfFile()
            fh.write(Data(line.utf8))
            try? fh.close()
        } else {
            try? Data(line.utf8).write(to: u)
        }
    }

    private func rotateIfNeeded(_ u: URL) {
        let fm = FileManager.default
        guard let size = (try? fm.attributesOfItem(atPath: u.path))?[.size] as? UInt64,
              size > Log.maxBytes else { return }
        let old = u.appendingPathExtension("1")
        try? fm.removeItem(at: old)
        try? fm.moveItem(at: u, to: old)
    }
}
