import Foundation

/// Quina VPN té l'usuari connectada, segons `scutil --nc list`.
///
/// Abans el mode estricte deduïa "hi ha VPN" de si hi havia algun túnel aixecat
/// amb adreça global. Això comptava iCloud Private Relay, que crea un `utun`
/// de veritat: amb Private Relay actiu el kill switch no es desarmava mai (es
/// pensava que hi havia una VPN) i el que quedava permès era el túnel d'Apple.
/// El que interessa no és si hi ha túnels, sinó si l'usuari té una VPN
/// connectada.
public enum VPNService {
    /// Noms dels serveis VPN connectats.
    ///
    /// Cada línia útil de `scutil --nc list` té aquesta forma:
    ///
    ///     * (Connected)     <uuid> Nom del servei    [VPN:IKEv2]
    public static func connected(from list: String) -> [String] {
        var out: [String] = []
        for raw in list.split(separator: "\n") {
            let line = String(raw)
            guard line.contains("(Connected)"), let brace = line.firstIndex(of: "[") else { continue }
            let fields = line[..<brace].split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let uuid = fields.firstIndex(where: isUUID), uuid + 1 < fields.endIndex else { continue }
            let name = fields[(uuid + 1)...].joined(separator: " ")
            if !name.isEmpty && !out.contains(name) { out.append(name) }
        }
        return out
    }

    static func isUUID(_ s: Substring) -> Bool {
        s.count == 36 && s.filter { $0 == "-" }.count == 4
    }
}

/// Decisió de "hi ha VPN?", amb el que sapiguem en cada moment.
public enum VPNPolicy {
    /// - `services` nil vol dir que no ho hem pogut consultar: caiem al senyal
    ///   antic (algun túnel aixecat amb adreça global).
    public static func vpnUp(services: [String]?, tunnels: [String]) -> Bool {
        if let services { return !services.isEmpty }
        return !tunnels.isEmpty
    }
}
