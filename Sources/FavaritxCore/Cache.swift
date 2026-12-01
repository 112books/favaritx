import Foundation

public final class DNSCache: @unchecked Sendable {
    private struct Entry {
        var data: [UInt8]
        var expiry: Date
    }

    private let lock = NSLock()
    private var storage: [String: Entry] = [:]
    private let capacity: Int

    public init(capacity: Int = 8000) { self.capacity = capacity }

    public static func key(_ q: DNSWire.Question) -> String {
        "\(q.name)|\(q.qtype)"
    }

    public func get(_ key: String) -> [UInt8]? {
        lock.lock(); defer { lock.unlock() }
        guard let e = storage[key] else { return nil }
        if e.expiry <= Date() { storage.removeValue(forKey: key); return nil }
        return e.data
    }

    public func put(_ key: String, data: [UInt8], ttl: UInt32) {
        lock.lock(); defer { lock.unlock() }
        if storage.count > capacity { evictLocked() }
        storage[key] = Entry(data: data, expiry: Date().addingTimeInterval(Double(ttl)))
    }

    public func flush() {
        lock.lock(); storage.removeAll(); lock.unlock()
    }

    public var count: Int {
        lock.lock(); defer { lock.unlock() }
        return storage.count
    }

    private func evictLocked() {
        let now = Date()
        storage = storage.filter { $0.value.expiry > now }
        if storage.count > capacity {
            let excess = storage.count - capacity
            for k in storage.keys.prefix(excess) { storage.removeValue(forKey: k) }
        }
    }
}
