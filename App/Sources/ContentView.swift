// Licensed under the GNU Affero General Public License v3.0 or later. See /LICENSE.

import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var session = DiagnosticSession()
    @State private var includeTagSix = false
    @State private var copied = false

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("État")) {
                    Text(session.status)
                    Button("Rechercher la montre") { session.scan() }
                    Button("Déconnecter") { session.disconnect() }
                }
                Section(header: Text("Appareils")) {
                    ForEach(session.devices) { device in
                        Button {
                            session.connect(device)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(device.name)
                                Text(device.note).font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
                Section(header: Text("Test LinkParams")) {
                    Toggle("Ajouter le tag 0x06", isOn: $includeTagSix)
                    ForEach(session.writable, id: \.self) { uuid in
                        Button("Envoyer sur \(uuid)") {
                            session.sendLinkParams(to: uuid, includeTagSix: includeTagSix)
                        }
                    }
                }
                Section(header: Text("Apple Santé")) {
                    Button("Tester l'accès") {
                        HealthCheck.run { session.log($0) }
                    }
                }
                Section(header: Text("Journal")) {
                    Button(copied ? "Copié" : "Copier le journal") {
                        UIPasteboard.general.string = session.logText
                        copied = true
                    }
                    Button("Effacer") {
                        session.clearLog()
                        copied = false
                    }
                    ForEach(Array(session.lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(.caption, design: .monospaced))
                    }
                }
            }
            .onChange(of: session.lines.count) { _ in copied = false }
            .navigationTitle("Diagnostic Montre")
        }
        .navigationViewStyle(.stack)
    }
}
