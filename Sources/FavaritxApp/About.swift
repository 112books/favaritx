import SwiftUI
import AppKit

struct AboutView: View {
    private var version: String {
        let i = Bundle.main.infoDictionary
        let v = i?["CFBundleShortVersionString"] as? String ?? "?"
        let b = i?["FavaritxBuild"] as? String ?? "local"
        return "Versio \(v) · \(b)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                Divider()
                help
                Divider()
                credits
                Divider()
                footer
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 560, height: 640)
    }

    private var header: some View {
        HStack(spacing: 14) {
            if let logo = NSImage(named: "logo") {
                Image(nsImage: logo).resizable().scaledToFit().frame(height: 56)
            } else {
                Image(systemName: "light.beacon.max").font(.system(size: 40))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Favàritx Tallafoc").font(.title2.weight(.semibold))
                Text("Privadesa de la xarxa per a macOS").font(.callout).foregroundStyle(.secondary)
                Text(version).font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
        }
    }

    private var help: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Que vol dir cada cosa").font(.headline)
            helpRow("DNS xifrat", "Les consultes de noms de domini viatgen xifrades cap al servidor que triis, i no en clar cap al teu operador.")
            helpRow("Domini filtrat", "Un domini de publicitat, rastreig o telemetria que el tallafoc no deixa resoldre.")
            helpRow("Talla la connexio", "Bloqueja aquella adreca remota a pf. Altres apps que la facin servir tambe quedaran afectades.")
            helpRow("Tanca l'aplicacio", "Envia SIGTERM al proces, com un Cmd+Q. L'aplicacio pot tornar-se a obrir.")
            helpRow("Mode estricte", "Bloqueja tota la sortida per la xarxa fisica. Pensat per quan fas servir una VPN: si cau, no s'escola res.")
            helpRow("Perfil", "Un joc de servidor, llistes i estrictesa associat a una xarxa wifi concreta.")
        }
    }

    private func helpRow(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption.weight(.semibold))
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var credits: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Credit").font(.headline)
            credit("Swift, Foundation, Network.framework, SwiftUI, AppKit", "Apple · frameworks del sistema")
            credit("Resolucio DNS xifrada (DNS-over-HTTPS, RFC 8484)", "Quad9 · quad9.net")
            credit("Llistes de dominis", "StevenBlack/hosts (MIT) · 1Hosts Lite (CC BY-SA 4.0)")
            credit("Protocol DNS (RFC 1035)", "IETF")
            credit("Icones", "SF Symbols · llicencia d'Apple")
            credit("Logotip", "El far de Favaritx, a Menorca")
            credit("Nucli del tallafoc", "pf (packet filter) de BSD · el sistema")
        }
    }

    private func credit(_ what: String, _ who: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(what).font(.caption).frame(width: 250, alignment: .leading)
            Text(who).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Llicencia GPL-3.0. Programari lliure: el pots fer servir, estudiar, modificar i compartir.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                if let u = URL(string: "https://linuxbcn.com/favarix-tallafocs/") {
                    Link("Pagina del projecte", destination: u)
                }
                if let u = URL(string: "https://github.com/112books/favaritx") {
                    Link("Codi font", destination: u)
                }
            }
            .font(.callout)
            Text("Favàritx es un projecte de linuxbcn.").font(.caption2).foregroundStyle(.tertiary)
        }
    }
}
