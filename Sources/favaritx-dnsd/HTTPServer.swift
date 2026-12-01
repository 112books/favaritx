import Foundation
import Network
import FavaritxCore

/// Tiny HTTP/1.1 server on loopback, used as the local control API.
final class HTTPServer {
    struct Request {
        let method: String
        let path: String
        let query: [String: String]
        let headers: [String: String]
        let body: Data
    }

    typealias Handler = (Request) -> (Int, Any)

    private let port: UInt16
    private let token: String
    private let handler: Handler
    private let queue = DispatchQueue(label: "favaritx.http", qos: .userInitiated, attributes: .concurrent)
    private var listener: NWListener?

    init(port: UInt16, token: String, handler: @escaping Handler) {
        self.port = port
        self.token = token
        self.handler = handler
    }

    func start() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let l = try NWListener(using: params)
        l.newConnectionHandler = { [weak self] conn in
            guard let self else { conn.cancel(); return }
            conn.start(queue: self.queue)
            self.read(conn, buffer: Data())
        }
        l.stateUpdateHandler = { state in
            switch state {
            case .ready: Log.shared.info("API escoltant a http://127.0.0.1:\(self.port)")
            case .failed(let e): Log.shared.error("API ha fallat: \(e)")
            default: break
            }
        }
        l.start(queue: queue)
        self.listener = l
    }

    private func read(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }

            if let sep = Self.findHeaderEnd(buf) {
                let headerData = buf[..<sep.lowerBound]
                let head = String(decoding: headerData, as: UTF8.self)
                let lines = head.components(separatedBy: "\r\n")
                let firstLine = lines.first ?? ""
                let parts = firstLine.split(separator: " ")
                guard parts.count >= 2 else { return self.respond(conn, 400, ["error": "bad request"]) }
                let method = String(parts[0])
                let target = String(parts[1])
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    guard let idx = line.firstIndex(of: ":") else { continue }
                    let k = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                    let v = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                    headers[k] = v
                }
                let contentLength = Int(headers["content-length"] ?? "0") ?? 0
                // un valor negatiu feia petar el dimoni (rang invàlid) abans de comprovar el token
                guard contentLength >= 0, contentLength <= 1 << 20 else {
                    return self.respond(conn, 400, ["error": "content-length invalid"])
                }
                let bodyStart = sep.upperBound
                if buf.count - bodyStart < contentLength {
                    return self.read(conn, buffer: buf)   // need more body
                }
                let body = Data(buf[bodyStart..<(bodyStart + contentLength)])

                let comps = target.components(separatedBy: "?")
                let path = comps[0]
                var query: [String: String] = [:]
                if comps.count > 1 {
                    for pair in comps[1].components(separatedBy: "&") where !pair.isEmpty {
                        let kv = pair.components(separatedBy: "=")
                        query[kv[0].removingPercentEncoding ?? kv[0]] =
                            kv.count > 1 ? (kv[1].removingPercentEncoding ?? kv[1]) : ""
                    }
                }

                let auth = headers["authorization"] ?? ""
                if !self.token.isEmpty && auth != "Bearer \(self.token)" {
                    return self.respond(conn, 401, ["error": "unauthorized"])
                }

                let req = Request(method: method, path: path, query: query, headers: headers, body: body)
                let (code, payload) = self.handler(req)
                self.respond(conn, code, payload)
                return
            }

            if error != nil || isComplete {
                conn.cancel()
                return
            }
            if buf.count > 1 << 20 { conn.cancel(); return }
            self.read(conn, buffer: buf)
        }
    }

    private static func findHeaderEnd(_ data: Data) -> Range<Data.Index>? {
        guard let r = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        return r.lowerBound..<r.upperBound
    }

    private func respond(_ conn: NWConnection, _ code: Int, _ payload: Any) {
        let body: Data = (try? JSONSerialization.data(withJSONObject: payload, options: [])) ?? Data("{}".utf8)
        let reason: String
        switch code {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        default: reason = "Error"
        }
        var head = "HTTP/1.1 \(code) \(reason)\r\n"
        head += "Content-Type: application/json\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
    }
}
