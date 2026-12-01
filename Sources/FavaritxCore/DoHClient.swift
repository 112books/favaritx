import Foundation

/// Minimal RFC 8484 DNS-over-HTTPS client.
public final class DoHClient: @unchecked Sendable {
    private var endpoints: [URL]
    private let session: URLSession
    private let lock = NSLock()
    public private(set) var lastError: String?

    public init(endpoints: [URL]) {
        self.endpoints = endpoints
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 10
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
    }

    public func setEndpoints(_ urls: [URL]) {
        lock.lock(); endpoints = urls; lock.unlock()
    }

    public func query(_ message: [UInt8]) async throws -> [UInt8] {
        let eps: [URL] = lock.withLock { endpoints }
        var lastErr: Error = DoHError.noEndpoint
        for url in eps {
            do {
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue("application/dns-message", forHTTPHeaderField: "Content-Type")
                req.setValue("application/dns-message", forHTTPHeaderField: "Accept")
                req.httpBody = Data(message)
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                    throw DoHError.badStatus((resp as? HTTPURLResponse)?.statusCode ?? -1)
                }
                guard data.count >= 12 else { throw DoHError.empty }
                lastError = nil
                return [UInt8](data)
            } catch {
                lastErr = error
                lastError = "\(url.host ?? "?"): \(error.localizedDescription)"
            }
        }
        throw lastErr
    }
}

public enum DoHError: Error, CustomStringConvertible {
    case noEndpoint
    case badStatus(Int)
    case empty

    public var description: String {
        switch self {
        case .noEndpoint: return "cap servidor DoH configurat"
        case .badStatus(let s): return "HTTP \(s)"
        case .empty: return "resposta buida"
        }
    }
}
