import Foundation
import Network
import FavaritxCore

/// DNS listener on both UDP (the normal case) and TCP (truncated/fallback).
final class DNSServer {
    private let resolver: Resolver
    private let queue = DispatchQueue(label: "favaritx.dns", qos: .userInitiated, attributes: .concurrent)
    private var udp: NWListener?
    private var tcp: NWListener?

    init(resolver: Resolver) { self.resolver = resolver }

    /// NWListener crea una NWConnection per cada flux (IP+port d'origen) i no
    /// la tanca mai: el resolutor del sistema canvia de port sovint, i sense
    /// això les connexions i els sockets s'acumulen.
    static let idleTimeout: TimeInterval = 20

    private final class Activity: @unchecked Sendable {
        private let lock = NSLock()
        private var last = Date()
        func touch() { lock.lock(); last = Date(); lock.unlock() }
        var idle: TimeInterval { lock.lock(); defer { lock.unlock() }; return Date().timeIntervalSince(last) }
    }

    private func watchIdle(_ conn: NWConnection, _ act: Activity) {
        queue.asyncAfter(deadline: .now() + DNSServer.idleTimeout) { [weak self] in
            if case .cancelled = conn.state { return }
            if case .failed = conn.state { return }
            if act.idle >= DNSServer.idleTimeout { conn.cancel() } else { self?.watchIdle(conn, act) }
        }
    }

    func start(port: UInt16) throws {
        let p = NWEndpoint.Port(rawValue: port)!
        // només loopback: no volem ser un resolutor obert per a la xarxa local
        let local = NWEndpoint.hostPort(host: "127.0.0.1", port: p)

        let uParams = NWParameters.udp
        uParams.allowLocalEndpointReuse = true
        uParams.requiredLocalEndpoint = local
        let u = try NWListener(using: uParams)
        u.newConnectionHandler = { [weak self] conn in
            guard let self else { conn.cancel(); return }
            conn.start(queue: self.queue)
            let act = Activity()
            self.watchIdle(conn, act)
            self.receiveUDP(conn, act)
        }
        u.stateUpdateHandler = { state in
            switch state {
            case .ready: Log.shared.info("DNS/UDP escoltant al port \(port)")
            case .failed(let e):
                Log.shared.error("DNS/UDP ha fallat: \(e)")
                exit(1)
            default: break
            }
        }
        u.start(queue: queue)
        self.udp = u

        let tParams = NWParameters.tcp
        tParams.allowLocalEndpointReuse = true
        tParams.requiredLocalEndpoint = local
        let t = try NWListener(using: tParams)
        t.newConnectionHandler = { [weak self] conn in
            guard let self else { conn.cancel(); return }
            conn.start(queue: self.queue)
            let act = Activity()
            self.watchIdle(conn, act)
            self.receiveTCP(conn, buffer: Data(), act)
        }
        t.stateUpdateHandler = { state in
            if case .failed(let e) = state { Log.shared.error("DNS/TCP ha fallat: \(e)") }
        }
        t.start(queue: queue)
        self.tcp = t
    }

    // MARK: UDP

    private func receiveUDP(_ conn: NWConnection, _ act: Activity) {
        conn.receiveMessage { [weak self] data, _, _, error in
            guard let self else { return }
            act.touch()
            if let data, !data.isEmpty {
                let bytes = [UInt8](data)
                let client = conn.endpoint.debugDescription
                Task {
                    if let resp = await self.resolver.handle(query: bytes, client: client) {
                        conn.send(content: Data(resp), completion: .contentProcessed { _ in })
                    }
                }
            }
            if error == nil { self.receiveUDP(conn, act) } else { conn.cancel() }
        }
    }

    // MARK: TCP (2-byte length prefix, RFC 1035 4.2.2)

    private func receiveTCP(_ conn: NWConnection, buffer: Data, _ act: Activity) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65535) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            act.touch()
            var buf = buffer
            if let data { buf.append(data) }

            while buf.count >= 2 {
                let len = Int(buf[0]) << 8 | Int(buf[1])
                guard len > 0, buf.count >= len + 2 else { break }
                let msg = [UInt8](buf[2..<(2 + len)])
                buf.removeFirst(2 + len)
                Task {
                    if let resp = await self.resolver.handle(query: msg, client: conn.endpoint.debugDescription) {
                        var out = Data()
                        out.append(UInt8((resp.count >> 8) & 0xFF))
                        out.append(UInt8(resp.count & 0xFF))
                        out.append(contentsOf: resp)
                        conn.send(content: out, completion: .contentProcessed { _ in })
                    }
                }
            }

            if error != nil || isComplete {
                conn.cancel()
                return
            }
            self.receiveTCP(conn, buffer: buf, act)
        }
    }
}
