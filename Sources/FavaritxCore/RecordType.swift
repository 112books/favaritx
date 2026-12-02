import Foundation

/// Un tipus de registre DNS, amb què vol dir i per què importa en aquest projecte.
///
/// Serveix perquè ni el registre ni el panell ensenyin mai un número solt, i
/// perquè la llegenda surti del mateix lloc que el codi fa servir per escriure
/// el nom del tipus.
public struct RecordType: Sendable, Identifiable, Equatable {
    public let code: UInt16
    public let name: String
    /// Què és, en una línia.
    public let summary: String
    /// Per què importa per al filtre. Buit si no té res d'especial.
    public let filterNote: String

    public var id: UInt16 { code }

    public init(code: UInt16, name: String, summary: String, filterNote: String = "") {
        self.code = code
        self.name = name
        self.summary = summary
        self.filterNote = filterNote
    }

    public static func info(_ code: UInt16) -> RecordType? { byCode[code] }

    public static func name(_ code: UInt16) -> String {
        info(code)?.name ?? "T\(code)"
    }

    static let byCode: [UInt16: RecordType] = Dictionary(
        all.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })

    /// Els tipus que se sap explicar. No és la llista completa de l'IANA: només
    /// els que es veuen en un Mac de cada dia.
    public static let all: [RecordType] = [
        RecordType(code: 1, name: "A", summary: "Adreça IPv4: on s'ha de connectar.",
                   filterNote: "És el que demana gairebé tot a l'inici."),
        RecordType(code: 28, name: "AAAA", summary: "Adreça IPv6.",
                   filterNote: "Es demana sempre, encara que la xarxa no tingui IPv6: per això no n'hi ha prou de filtrar la A."),
        RecordType(code: 5, name: "CNAME", summary: "Àlies: aquest nom és un altre nom.",
                   filterNote: "El que compta és el nom final, i per això es mira el sufix sencer."),
        RecordType(code: 65, name: "HTTPS", summary: "Paràmetres del servei HTTP: port, hints d'adreça i clau de xifrat (ECH).",
                   filterNote: "Els navegadors el demanen abans de connectar. Pot dur ipv4hint/ipv6hint: si només es filtrés la A, per aquí s'escaparia l'adreça. Com que es bloqueja el nom, cau igual."),
        RecordType(code: 64, name: "SVCB", summary: "Com HTTPS, però per a qualsevol servei.",
                   filterNote: "Mateix cas que HTTPS: pot portar adreces a dins."),
        RecordType(code: 15, name: "MX", summary: "Servidor de correu del domini.",
                   filterNote: "Si el nom està bloquejat, el correu d'aquell domini també deixa de resoldre's."),
        RecordType(code: 16, name: "TXT", summary: "Text lliure: SPF, DKIM, verificacions de domini.",
                   filterNote: "Els filtres de xarxa no l'han de tocar mai."),
        RecordType(code: 2, name: "NS", summary: "Servidors de noms que porten la zona."),
        RecordType(code: 6, name: "SOA", summary: "Capçalera de la zona: número de sèrie i responsables."),
        RecordType(code: 12, name: "PTR", summary: "Resolució inversa: d'adreça a nom.",
                   filterNote: "És el que fa que un registre ensenyi noms en lloc d'IPs."),
        RecordType(code: 33, name: "SRV", summary: "Servei, protocol, port i destí (SIP, Kerberos, impressores...)."),
        RecordType(code: 35, name: "NAPTR", summary: "Reescriptura de noms per a serveis."),
        RecordType(code: 43, name: "DS", summary: "Empremta de la clau DNSSEC de la zona."),
        RecordType(code: 48, name: "DNSKEY", summary: "Clau pública de DNSSEC."),
        RecordType(code: 52, name: "TLSA", summary: "Empremta del certificat d'un servei (DANE)."),
        RecordType(code: 257, name: "CAA", summary: "Quines autoritats poden emetre certificats per a aquest domini.",
                   filterNote: "Protegeix el domini de certificats no volguts."),
        RecordType(code: 256, name: "URI", summary: "Una adreça de servei dins el DNS."),
        RecordType(code: 255, name: "ANY", summary: "Demana tots els registres de cop.",
                   filterNote: "Poc habitual, i molts resolutors el refusen."),
    ]
}
