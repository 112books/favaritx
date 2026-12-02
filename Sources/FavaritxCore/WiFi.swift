import Foundation

/// Quin wifi tenim posat.
public enum WiFi {
    /// SSID a partir de la sortida de `ipconfig getsummary <iface>`.
    ///
    /// En Macs amb wifi a `en1` o amb cable i wifi alhora, preguntar sempre
    /// `en0` donava un perfil equivocat o cap. Aquí només es tradueix el text:
    /// qui decideix quines interfícies mirar és el controlador.
    public static func ssid(fromSummary out: String) -> String? {
        for line in out.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("SSID :") else { continue }
            let v = t.dropFirst(6).trimmingCharacters(in: .whitespaces)
            // macOS amaga l'SSID si no tenim permís de localització
            if !v.isEmpty && v != "<redacted>" { return v }
        }
        return nil
    }

    /// Interfícies que poden portar wifi: les `en*` aixecades.
    public static func candidateInterfaces() -> [String] {
        PF.activeInterfaces().filter { $0.hasPrefix("en") }
    }
}
