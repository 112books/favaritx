import Foundation

/// Com tracta Favàritx el que té a la llista.
public enum DNSMode: String, Codable, Sendable, CaseIterable {
    /// Bloqueja de veritat: respon NXDOMAIN.
    case enforcing
    /// Només observa: ho apunta com a `would_block` i ho deixa passar.
    /// Serveix per veure què faria una llista nova abans d'activar-la.
    case monitor
}

/// Una decisió de l'usuari sobre un domini, amb data i motiu.
///
/// Abans això era un `[String]` pelat: al cap d'un mes ningú no sabia per què
/// `doubleclick.net` era a la llista blanca. LuLu fa el mateix amb taula de
/// regles, i té raó.
public struct Rule: Codable, Sendable, Identifiable, Equatable {
    public enum Action: String, Codable, Sendable {
        case allow, block
    }

    public var domain: String
    public var action: Action
    /// nil = regla importada d'un `allowlist` vell, no sabem quan es va crear.
    public var at: Date?
    public var note: String?

    public var id: String { action.rawValue + ":" + domain }

    public init(domain: String, action: Action, at: Date? = Date(), note: String? = nil) {
        self.domain = domain
        self.action = action
        self.at = at
        self.note = note
    }
}

/// Què cal fer amb una consulta, abans de tocar res.
public enum BlockAction: Sendable, Equatable {
    case forward    // ni protecció ni llista: endavant
    case observe    // és a la llista però estem en mode monitor
    case block      // NXDOMAIN
}

public enum BlockDecision {
    /// Separada del Resolver perquè es pugui provar sense xarxa ni DoH.
    public static func decide(enabled: Bool, mode: DNSMode, blocked: Bool) -> BlockAction {
        guard enabled else { return .forward }
        guard blocked else { return .forward }
        return mode == .monitor ? .observe : .block
    }
}
