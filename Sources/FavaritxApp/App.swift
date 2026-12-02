import SwiftUI
import AppKit
import FavaritxCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Comencem a consultar el motor de seguida: si esperéssim que
        // s'obrís la finestra, la icona de la barra de menú mostraria
        // "no respon" fins que l'usuari hi entrés.
        Task { @MainActor in Model.shared.start() }
    }
}

@main
struct FavaritxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = Model.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Label("Favàritx Tallafoc", systemImage: model.menuIcon)
        }
        .menuBarExtraStyle(.menu)

        Window("Favàritx Tallafoc — privadesa de la xarxa", id: "dashboard") {
            Dashboard(model: model)
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 820, height: 580)

        Window("Sobre Favàritx Tallafoc", id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 560, height: 640)
    }
}

struct MenuContent: View {
    @ObservedObject var model: Model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            Text("Favàritx Tallafoc")
                .font(.headline)
            Text(model.statusText)
            if model.reachable {
                Text("Bloquejos avui: \(model.blocked) · Dominis filtrats: \(model.rules.formatted())")
            } else {
                Text("El motor no respon")
            }

            Divider()

            Button(model.enabled ? "Pausa la protecció" : "Activa la protecció") {
                Task { await model.setEnabled(!model.enabled) }
            }
            .disabled(!model.reachable || model.busy)

            Button("Obre el panell…") {
                openWindow(id: "dashboard")
                NSApp.activate(ignoringOtherApps: true)
            }

            Divider()
            Menu("Ajustos avançats") {
                if model.killSwitch {
                    Button("Desactiva el mode estricte") {
                        Task { await model.setKillSwitch(false) }
                    }
                    Text("Mode estricte actiu · VPN: \(model.vpnLabel)")
                } else {
                    Button("Activa el mode estricte…") {
                        Task { await model.requestKillSwitch(true) }
                    }
                    Text(model.vpn.isEmpty
                         ? "Sense VPN: el mode estricte et talla la xarxa"
                         : "VPN detectada: \(model.vpnLabel)")
                }
                if !model.profileNames.isEmpty {
                    Divider()
                    ForEach(model.profileNames, id: \.name) { p in
                        Button(p.name + (p.kill ? "  (estricte)" : "")) {
                            Task { await model.applyProfile(p.name) }
                        }
                    }
                }
                Divider()
                Button("Recarrega llistes") { Task { await model.reloadLists() } }
                    .disabled(!model.reachable || model.busy)
                Button("Actualitza llistes (xarxa)") { Task { await model.updateLists() } }
                    .disabled(!model.reachable || model.busy)
            }

            Divider()

            Button("Sobre Favàritx Tallafoc…") {
                openWindow(id: "about")
                NSApp.activate(ignoringOtherApps: true)
            }

            Button("Surt") { NSApp.terminate(nil) }
        }
    }
}
