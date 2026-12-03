import SwiftUI
import AppKit
import FavaritxCore

/// Estat local de la pestanya de connexions.
/// (No fem servir @State perque el plugin de macros de SwiftUI nomes ve amb
///  Xcode complet, i aixo s'ha de poder compilar amb les Command Line Tools.)
final class ConnectionsUI: ObservableObject {
    @Published var selection = Set<APIClient.Conn.ID>()
    @Published var search = ""
    @Published var killCandidate: APIClient.Conn?
    @Published var showKill = false
}

struct ConnectionsPane: View {
    @ObservedObject var model: Model
    @StateObject private var ui = ConnectionsUI()

    private var filtered: [APIClient.Conn] {
        let q = ui.search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return model.connections }
        return model.connections.filter {
            $0.process.lowercased().contains(q) || $0.remote.contains(q)
        }
    }

    private var selectedConns: [APIClient.Conn] {
        filtered.filter { ui.selection.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            if filtered.isEmpty {
                ContentUnavailableView(
                    model.connections.isEmpty ? "Cap connexio externa" : "Sense resultats",
                    systemImage: model.connections.isEmpty ? "network.slash" : "magnifyingglass",
                    description: Text(model.connections.isEmpty
                        ? "Quan una aplicacio enviï dades a internet, apareixera aqui amb el seu nom."
                        : "Prova amb un altre nom d'aplicacio o adreca.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table
            }
            Divider()
            actionBar
        }
        .confirmationDialog(
            ui.killCandidate.map { "Tancar \($0.app)?" } ?? "Tancar l'aplicacio?",
            isPresented: $ui.showKill,
            titleVisibility: .visible,
            presenting: ui.killCandidate
        ) { c in
            Button("Tanca \(c.app)", role: .destructive) {
                Task { await model.terminate(pid: c.pid, name: c.app) }
            }
            Button("Cancel-la", role: .cancel) {}
        } message: { c in
            Text("S'enviara SIGTERM al proces '\(c.process)' (pid \(c.pid)).")
        }
    }

    /// Icona real de l'executable. NSWorkspace la treu del camí, sense permisos
    /// especials, i fa que la llista es llegeixi d'un cop d'ull.
    @ViewBuilder private func appIcon(_ path: String) -> some View {
        if path.isEmpty {
            Image(systemName: "app.fill").font(.caption2).foregroundStyle(.tertiary)
        } else {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Cerca una aplicacio o una adreca", text: $ui.search)
                .textFieldStyle(.plain)
            if !ui.search.isEmpty {
                Button { ui.search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
            }
            Divider().frame(height: 14)
            Text("\(filtered.count)").font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button { Task { await model.refresh() } } label: {
                Image(systemName: "arrow.clockwise")
            }.buttonStyle(.borderless)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var table: some View {
        Table(filtered, selection: $ui.selection) {
            TableColumn("Aplicacio") { c in
                HStack(spacing: 6) {
                    appIcon(c.path)
                        .frame(width: 16, height: 16)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(c.app).font(.callout)
                        if c.process != c.app {
                            Text(c.process).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .width(min: 160, ideal: 220)

            TableColumn("Destinacio") { c in
                Text("\(c.remote):\(c.port)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .width(min: 150, ideal: 210)

            TableColumn("Estat") { c in
                if model.blockedIPs.contains(c.remote) {
                    Label("Tallada", systemImage: "hand.raised.fill")
                        .font(.caption).foregroundStyle(.red)
                } else {
                    Label("Oberta", systemImage: "circle.fill")
                        .font(.caption).foregroundStyle(.green)
                }
            }
            .width(min: 80, ideal: 90)
        }
        .tableStyle(.inset)
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                let ips = Set(selectedConns.map(\.remote))
                Task { for ip in ips { await model.blockEndpoint(ip) } }
            } label: {
                Label("Talla la connexio", systemImage: "hand.raised")
            }
            .disabled(ui.selection.isEmpty)

            Button {
                guard let c = selectedConns.first else { return }
                ui.killCandidate = c
                ui.showKill = true
            } label: {
                Label("Tanca l'aplicacio...", systemImage: "xmark.octagon")
            }
            .disabled(ui.selection.count != 1)

            Spacer()

            if let msg = model.lastAction {
                Text(msg).font(.caption).foregroundStyle(.secondary)
            } else if ui.selection.isEmpty {
                Text("Selecciona una fila per actuar-hi")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

// MARK: - Navegadors

struct BrowsersPane: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Navegadors detectats").font(.headline)
                Spacer()
                Button { Task { await model.loadBrowsers() } } label: {
                    Label("Comprova", systemImage: "arrow.clockwise")
                }.buttonStyle(.borderless).font(.caption)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)

            if model.browsers.isEmpty {
                ContentUnavailableView(
                    "Cap navegador detectable",
                    systemImage: "safari",
                    description: Text("Obre un navegador i torna a fer clic a Comprova.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.browsers) { b in
                    row(b)
                }
                .listStyle(.inset)
            }

            if model.browsers.contains(where: { !$0.readable }) {
                permissionBar
            }
        }
        .task { await model.loadBrowsers() }
    }

    private func row(_ b: APIClient.BrowserStatus) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon(b))
                .foregroundStyle(color(b))
                .font(.title3)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(b.browser).font(.callout)
                    if b.running {
                        Text("obert").font(.caption2)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                }
                Text(message(b)).font(.caption).foregroundStyle(color(b))
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }

    private func icon(_ b: APIClient.BrowserStatus) -> String {
        if b.bypassing { return "exclamationmark.triangle.fill" }
        if !b.readable { return "questionmark.circle.fill" }
        return "checkmark.seal.fill"
    }

    private func color(_ b: APIClient.BrowserStatus) -> Color {
        if b.bypassing { return .orange }
        if !b.readable { return .secondary }
        return .green
    }

    private func message(_ b: APIClient.BrowserStatus) -> String {
        if b.bypassing { return "Fa servir el seu propi DNS xifrat: es salta el filtre." }
        if !b.readable { return "No puc llegir la seva configuracio (macOS la protegeix)." }
        return "Fa servir el DNS del sistema: protegit pel tallafoc."
    }

    private var permissionBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Per comprovar-ho cal Acces Total al Disc per al motor.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Obre els Ajustos") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
                Button("Copia la ruta del motor") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("/usr/local/libexec/favaritx/favaritx-dnsd", forType: .string)
                }
                .controlSize(.small)
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}