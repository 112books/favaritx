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

    private func write(_ level: String, _ msg: String) {
        let line = "[\(fmt.string(from: Date()))] \(level) \(msg)\n"
        FileHandle.standardError.write(Data(line.utf8))
        lock.lock()
        defer { lock.unlock() }
        guard let u = url else { return }
        if let fh = try? FileHandle(forWritingTo: u) {
            fh.seekToEndOfFile()
            fh.write(Data(line.utf8))
            try? fh.close()
        } else {
            try? Data(line.utf8).write(to: u)
        }
    }
}
