// Llista les finestres en pantalla i, si es passa un argument, només les del
// propietari que el contingui (per exemple: winid favaritx).
//
// Serveix per fer captures netes d'una sola finestra amb `screencapture -l`,
// sense haver d'ensenyar tot l'escriptori.
import Foundation
import CoreGraphics

let filter = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1].lowercased() : nil
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                      kCGNullWindowID) as? [[String: Any]] ?? []

for w in list {
    let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
    let name = w[kCGWindowName as String] as? String ?? ""
    let id = w[kCGWindowNumber as String] as? Int ?? 0
    let layer = w[kCGWindowLayer as String] as? Int ?? 0
    if let filter, !owner.lowercased().contains(filter) { continue }
    // layer 0 = finestra normal; la resta és barra de menú, notificacions...
    guard layer == 0 else { continue }
    print("\(id)\t\(owner)\t\(name)")
}