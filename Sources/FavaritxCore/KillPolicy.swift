import Foundation

/// Qui pot matar què des de l'API local.
///
/// El dimoni corre com a root i el token de l'API és llegible pel grup
/// `staff`, que a macOS vol dir qualsevol usuari. Sense aquesta comprovació,
/// `POST /api/kill` era un `kill` d'arrel a l'abast de tothom: es podia
/// aturar securityd, un VPN, sshd o el procés de qualsevol altre usuari.
///
/// La regla és la mínima que encara fa servir el panell: només processos de
/// l'usuari de la sessió gràfica, mai res de root i mai pi d'un altre usuari.
public enum KillPolicy {
    public static func mayKill(pid: Int32, consoleUID: uid_t, ownerUID: uid_t?) -> Bool {
        guard pid > 1 else { return false }              // kernel i launchd, mai
        guard let owner = ownerUID else { return false } // procés inexistent
        guard owner != 0 else { return false }           // res de root
        return owner == consoleUID
    }
}
