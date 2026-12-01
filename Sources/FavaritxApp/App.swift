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
            Label("Favàritx", systemImage: model.menuIcon)
        }
        .menuBarExtraStyle(.menu)

        Window("Favàritx — privacitat de la connexió", id: "dashboard") {
            Dashboard(model: model)
                .frame(minWidth: 700, minHeight: 480)
        }
        .defaultSize(width: 760, height: 540)
    }
}

struct MenuContent: View {
    @ObservedObject var model: Model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            Text(model.statusText)
            if model.reachable {
                Text("Bloquejats: \(model.blocked) · Dominis: \(model.rules)")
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

            Toggle("Mode estricte (kill switch)", isOn: Binding(
                get: { model.killSwitch },
                set: { v in Task { await model.setKillSwitch(v) } }
            ))
            .help("Bloqueja tota la sortida per la xarxa física si la VPN cau")

            if !model.profileNames.isEmpty {
                Menu("Perfils") {
                    ForEach(model.profileNames, id: \.name) { p in
                        Button(p.name + (p.kill ? "  (estricte)" : "")) {
                            Task { await model.applyProfile(p.name) }
                        }
                    }
                }
            }

            Divider()

            Button("Recarrega llistes") { Task { await model.reloadLists() } }
                .disabled(!model.reachable || model.busy)
            Button("Actualitza llistes (xarxa)") { Task { await model.updateLists() } }
                .disabled(!model.reachable || model.busy)

            Divider()

            Button("Surt") { NSApp.terminate(nil) }
        }
    }
}
