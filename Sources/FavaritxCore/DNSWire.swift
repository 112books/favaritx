import Foundation

public enum DNSWire {
    public struct Question {
        public let name: String
        public let qtype: UInt16
        public let qclass: UInt16
        public let endOffset: Int
    }

    public struct Message {
        public let id: UInt16
        public let flags: UInt16
        public var question: Question?
    }

    // MARK: header

    public static func header(_ b: [UInt8]) -> Message? {
        guard b.count >= 12 else { return nil }
        let id = (UInt16(b[0]) << 8) | UInt16(b[1])
        let flags = (UInt16(b[2]) << 8) | UInt16(b[3])
        return Message(id: id, flags: flags, question: parseQuestion(b))
    }

    public static func qr(_ flags: UInt16) -> Bool { (flags & 0x8000) != 0 }
    public static func opcode(_ flags: UInt16) -> UInt16 { (flags >> 11) & 0x0F }
    public static func rd(_ flags: UInt16) -> Bool { (flags & 0x0100) != 0 }

    // MARK: names

    /// Returns the decoded name starting at `start` and the offset just after it.
    static func readName(_ b: [UInt8], _ start: Int) -> (String, Int)? {
        var labels: [String] = []
        var off = start
        var after: Int? = nil
        var hops = 0
        while off < b.count {
            hops += 1
            if hops > 128 { return nil }
            let len = Int(b[off])
            if len == 0 { off += 1; if after == nil { after = off }; break }
            if len & 0xC0 == 0xC0 {
                guard off + 1 < b.count else { return nil }
                let ptr = Int((UInt16(b[off] & 0x3F) << 8) | UInt16(b[off + 1]))
                if after == nil { after = off + 2 }
                off = ptr
                continue
            }
            guard len < 64, off + 1 + len <= b.count else { return nil }
            labels.append(String(decoding: b[(off + 1)..<(off + 1 + len)], as: UTF8.self))
            off += 1 + len
        }
        guard let end = after else { return nil }
        return (labels.joined(separator: ".").lowercased(), end)
    }

    public static func parseQuestion(_ b: [UInt8]) -> Question? {
        guard b.count >= 12 else { return nil }
        let qd = (UInt16(b[4]) << 8) | UInt16(b[5])
        guard qd >= 1 else { return nil }
        guard let (name, end) = readName(b, 12) else { return nil }
        guard end + 4 <= b.count else { return nil }
        let qtype = (UInt16(b[end]) << 8) | UInt16(b[end + 1])
        let qclass = (UInt16(b[end + 2]) << 8) | UInt16(b[end + 3])
        return Question(name: name, qtype: qtype, qclass: qclass, endOffset: end + 4)
    }

    // MARK: responses

    /// Builds a response that echoes the question and carries `rcode` with no answer records.
    public static func errorResponse(query: [UInt8], questionEnd: Int, rcode: UInt8) -> [UInt8] {
        var out = Array(query[0..<min(questionEnd, query.count)])
        guard out.count >= 12 else { return out }
        let reqFlags = (UInt16(out[2]) << 8) | UInt16(out[3])
        let flags: UInt16 = 0x8000                    // QR = response
            | (reqFlags & 0x7800)                     // opcode
            | (reqFlags & 0x0100)                     // RD
            | 0x0080                                  // RA
            | UInt16(rcode & 0x0F)
        out[2] = UInt8(flags >> 8)
        out[3] = UInt8(flags & 0xFF)
        out[6] = 0; out[7] = 0                        // ANCOUNT
        out[8] = 0; out[9] = 0                        // NSCOUNT
        out[10] = 0; out[11] = 0                      // ARCOUNT
        return out
    }

    public static func servfail(query: [UInt8]) -> [UInt8] {
        let end = parseQuestion(query)?.endOffset ?? min(query.count, 12)
        return errorResponse(query: query, questionEnd: end, rcode: 2)
    }

    /// Minimum TTL across answer records, clamped to [30, 3600].
    public static func minTTL(_ b: [UInt8]) -> UInt32? {
        guard b.count >= 12 else { return nil }
        let ancount = (UInt16(b[6]) << 8) | UInt16(b[7])
        guard ancount > 0, let q = parseQuestion(b) else { return nil }
        var off = q.endOffset
        var ttlMin: UInt32 = .max
        for _ in 0..<Int(ancount) {
            guard let after = skipName(b, off) else { return nil }
            off = after
            guard off + 10 <= b.count else { return nil }
            let ttl = (UInt32(b[off + 4]) << 24) | (UInt32(b[off + 5]) << 16)
                | (UInt32(b[off + 6]) << 8) | UInt32(b[off + 7])
            let rdlen = Int((UInt16(b[off + 8]) << 8) | UInt16(b[off + 9]))
            off += 10 + rdlen
            guard off <= b.count else { return nil }
            if ttl < ttlMin { ttlMin = ttl }
        }
        guard ttlMin != .max else { return nil }
        return min(max(ttlMin, 30), 3600)
    }

    static func skipName(_ b: [UInt8], _ start: Int) -> Int? {
        var off = start
        var hops = 0
        while off < b.count {
            hops += 1
            if hops > 128 { return nil }
            let len = Int(b[off])
            if len == 0 { return off + 1 }
            if len & 0xC0 == 0xC0 { return off + 2 }
            off += 1 + len
        }
        return nil
    }

    public static func withID(_ b: [UInt8], _ id: UInt16) -> [UInt8] {
        guard b.count >= 2 else { return b }
        var out = b
        out[0] = UInt8(id >> 8)
        out[1] = UInt8(id & 0xFF)
        return out
    }

    public static func zeroedID(_ b: [UInt8]) -> [UInt8] {
        guard b.count >= 2 else { return b }
        var out = b
        out[0] = 0; out[1] = 0
        return out
    }

    public static func stringID(_ b: [UInt8]) -> String {
        guard b.count >= 2 else { return "?" }
        return String(format: "%04x", (UInt16(b[0]) << 8) | UInt16(b[1]))
    }
}
