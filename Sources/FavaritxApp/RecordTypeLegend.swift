import SwiftUI
import FavaritxCore

/// Llegenda dels tipus de registre DNS: què és cada cosa i per què importa.
///
/// Surt del mateix `RecordType.all` que fa servir el motor per escriure el nom
/// del tipus al registre, així que no pot quedar desfasada.
struct RecordTypeLegend: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Tipus de registre DNS").font(.headline)
                Spacer()
                Button("Tanca") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Favàritx bloqueja **noms**, no tipus de registre: si un domini és a la llista, tots els seus tipus responen NXDOMAIN i no hi ha cap d'aquests camins per esquivar-ho. L'excepció és el servidor DNS xifrat de Favàritx mateix, que el motor es respon sol.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(RecordType.all) { t in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(t.name)
                                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                                Text("(\(t.code))")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Text(t.summary).font(.caption)
                            if !t.filterNote.isEmpty {
                                Text(t.filterNote)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 470, height: 500)
    }
}
