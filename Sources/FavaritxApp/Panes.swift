import SwiftUI
import FavaritxCore

// MARK: - Connexions per aplicació

/// Qui parla amb qui. macOS no deixa interceptar per aplicació sense el
/// permís Network Extension d'Apple, però sí veure quina app obre cada
/// connexió i tallar-la.
struct ConnectionsPane: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Connexions obertes").font(.headline)
                Text("\(model.connections.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { Task { await model.refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                }.buttonStyle(.borderless)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            if model.connections.isEmpty {
                ContentUnavailableView("Cap connexió externa",
                                       systemImage: "network.slash",
                                       description: Text("Si n'hi ha, apareixeran aquí amb el nom de l'app."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.connections) { c in
                    HStack(spacing: 10) {
                        Image(systemName: "app.dashed")
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.process).font(.callout)
                            Text("\(c.remote):\(c.port)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Talla") { Task { await model.blockEndpoint(c.remote) } }
                            .buttonStyle(.borderless).font(.caption)
                            .help("Bloqueja aquesta adreça remota a pf")
                        Button("Tanca") { Task { await model.terminate(pid: c.pid) } }
                            .buttonStyle(.borderless).font(.caption)
                            .help("Envia SIGTERM al procés")
                    }
                    .padding(.vertical, 1)
                }
                .listStyle(.inset)
            }
        }
    }
}

// MARK: - Navegadors

struct BrowsersPane: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("DNS propi dels navegadors").font(.headline)
                Spacer()
                Button("Comprova") { Task { await model.loadBrowsers() } }
                    .buttonStyle(.borderless).font(.caption)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)

            if model.browsers.isEmpty {
                VStack(spacing: 8) {
                    Text("Sense dades dels navegadors").font(.callout)
                    Text("Fes clic a Comprova. Si surt buit, dona Acces Total al Disc a favaritx-dnsd (Ajustos del Sistema > Privadesa i seguretat).")
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.browsers) { b in
                    HStack(spacing: 10) {
                        Image(systemName: b.bypassing ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                            .foregroundStyle(b.bypassing ? .orange : .green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(b.browser).font(.callout)
                            Text(b.bypassing
                                 ? "DNS xifrat propi: es salta el filtre"
                                 : "Fa servir el DNS del sistema")
                                .font(.caption).foregroundStyle(b.bypassing ? .orange : .secondary)
                        }
                        Spacer()
                        Text(b.mode).font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 1)
                }
                .listStyle(.inset)

                Text("Perquè el filtre compti també al navegador, desactiva el seu \"DNS segur\": Firefox → Preferències → Privadesa → DNS sobre HTTPS: desactivat. Chrome/Brave/Edge → Privadesa i seguretat → DNS segur: desactivat.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }
        }
    }
}
