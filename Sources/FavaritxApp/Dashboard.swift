import SwiftUI
import AppKit
import FavaritxCore

struct Dashboard: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            statsBar
            Divider()
            tabsBar
            content
        }
        .task { model.start() }
    }

    private var tabsBar: some View {
        Picker("", selection: $model.tab) {
            Text("Activitat DNS").tag(0)
            Text("Connexions").tag(1)
            Text("Navegadors").tag(2)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var content: some View {
        switch model.tab {
        case 1: ConnectionsPane(model: model)
        case 2: BrowsersPane(model: model)
        default: logList
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            logoView

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Favàritx").font(.title2.weight(.bold))
                    Text("Tallafoc").font(.title3.weight(.regular)).foregroundStyle(.secondary)
                }
                Text(model.statusText).font(.callout).foregroundStyle(.secondary)
                Text(Self.versionLine)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .help("Versió de l'app i commit del codi amb què es va compilar")
            }

            Spacer()

            Toggle("Activa", isOn: Binding(
                get: { model.enabled },
                set: { v in Task { await model.setEnabled(v) } }
            ))
            .toggleStyle(.switch)
            .disabled(!model.reachable || model.busy)
        }
        .padding(20)
    }

    static var versionLine: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["FavaritxBuild"] as? String ?? "local"
        return "versió \(v) · \(build)"
    }

    @ViewBuilder private var logoView: some View {
        if let logo = NSImage(named: "logo") {
            Image(nsImage: logo)
                .resizable()
                .scaledToFit()
                .frame(height: 40)
                .opacity(model.reachable && model.enabled ? 1.0 : 0.45)
        } else {
            Image(systemName: model.menuIcon)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(model.enabled ? .green : .secondary)
        }
    }

    private var statsBar: some View {
        HStack(spacing: 24) {
            stat("Bloquejats", "\(model.blocked)", .red)
            stat("Resolts", "\(model.forwarded)", .blue)
            stat("Memòria cau", "\(model.cached)", .secondary)
            stat("Dominis a la llista", "\(model.rules)", .primary)
            Spacer()
            if !model.pfHooked {
                Label("pf.conf sense enganxar", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .help("Executa install.sh perquè la redirecció DNS sigui efectiva")
            }
            if model.killSwitch {
                Label(model.vpn.isEmpty ? "Mode estricte sense VPN" : "Mode estricte · \(model.vpnLabel)",
                      systemImage: model.vpn.isEmpty ? "exclamationmark.octagon.fill" : "lock.shield.fill")
                    .font(.caption)
                    .foregroundStyle(model.vpn.isEmpty ? .red : .orange)
                    .help(model.vpn.isEmpty
                          ? "Només surt trànsit pels túnels de VPN i no n'hi ha cap: et quedaràs sense xarxa. Es desarmarà sol als 5 minuts."
                          : "Només surt trànsit pels túnels de VPN.")
            }
            if let e = model.lastError {
                Label(e, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).lineLimit(1)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(.title3, design: .monospaced).weight(.semibold))
                .foregroundStyle(color)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
    }

    /// Ajuda emergent per a un tipus del registre (arriba ja com a nom, no com a número).
    private func qtypeHelp(_ name: String) -> String {
        RecordType.all.first { $0.name == name }?.summary ?? "Tipus de registre DNS"
    }

    private var logList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Activitat DNS").font(.headline)
                Spacer()
                Toggle("Només bloquejats", isOn: Binding(
                    get: { model.filterBlockedOnly },
                    set: { v in model.filterBlockedOnly = v; Task { await model.refresh() } }
                ))
                .toggleStyle(.checkbox)
                Toggle("Només observar", isOn: Binding(
                    get: { model.mode == "monitor" },
                    set: { v in Task { await model.setMode(v ? "monitor" : "enforcing") } }
                ))
                .toggleStyle(.checkbox)
                .help("No bloqueja res: apunta què hauria bloquejat, per ajustar les llistes sense trencar res")
                Button {
                    model.showLegend = true
                } label: { Image(systemName: "questionmark.circle") }
                    .buttonStyle(.borderless)
                    .help("Què vol dir cada tipus de registre (A, AAAA, HTTPS, SVCB...)")
                Button {
                    Task { await model.refresh() }
                } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .sheet(isPresented: $model.showLegend) { RecordTypeLegend() }

            if !model.reachable {
                VStack(spacing: 10) {
                    Text("El motor de Favàritx no respon.").font(.headline)
                    Text("Arrenca'l amb:  sudo favaritx-dnsd    o bé:  sudo launchctl kickstart -k system/com.favaritx.dnsd")
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(.secondary)
            } else {
                List(model.entries) { e in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(e.outcome == "blocked" ? Color.red :
                                  e.outcome == "would_block" ? Color.orange :
                                  e.outcome == "cached" ? Color.secondary : Color.blue)
                            .frame(width: 7, height: 7)
                        Text(e.domain).font(.system(.callout, design: .monospaced))
                        if e.isNew {
                            Text("nou")
                                .font(.system(size: 9, weight: .medium))
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.15))
                                .clipShape(Capsule())
                                .help("Primera vegada que es veu aquest domini des que el motor va arrencar")
                        }
                        Text(e.qtype).font(.caption2).foregroundStyle(.secondary)
                            .help(qtypeHelp(e.qtype))
                            .frame(width: 44, alignment: .leading)
                        Spacer()
                        Text(e.at, style: .time).font(.caption).foregroundStyle(.secondary)
                        if e.outcome == "blocked" {
                            Button("Permetre") { Task { await model.allow(e.domain) } }
                                .buttonStyle(.borderless)
                                .font(.caption)
                        } else {
                            Button("Bloquejar") { Task { await model.block(e.domain) } }
                                .buttonStyle(.borderless)
                                .font(.caption)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .listStyle(.inset)
            }
        }
    }
}
