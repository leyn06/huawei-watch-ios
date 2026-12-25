// Licensed under the GNU Affero General Public License v3.0 or later. See /LICENSE.

import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var session = DiagnosticSession()

    var body: some View {
        TabView {
            WatchTab(session: session)
                .tabItem { Label("Montre", systemImage: "applewatch") }
            HealthTab(session: session)
                .tabItem { Label("Santé", systemImage: "heart") }
            LogTab(session: session)
                .tabItem { Label("Journal", systemImage: "list.bullet.rectangle") }
        }
    }
}

/// One tab: a titled, scrolling stack of panels over the backdrop.
private struct Page<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) { content() }
                    .controlSize(.large)
                    .padding()
            }
            .background(Backdrop())
            .navigationTitle(title)
        }
        .navigationViewStyle(.stack)
    }
}

private struct WatchTab: View {
    @ObservedObject var session: DiagnosticSession
    @State private var includeTagSix = false

    var body: some View {
        Page(title: "Montre") {
            HeaderPanel(symbol: "applewatch.radiowaves.left.and.right",
                        title: session.status,
                        detail: "Les échanges avec la montre sont dans l'onglet Journal.",
                        tint: .blue)
            Button { session.scan() } label: {
                Label("Rechercher la montre", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
            }
            .prominentGlassButton()
            Button { session.disconnect() } label: {
                Label("Déconnecter", systemImage: "xmark.circle").frame(maxWidth: .infinity)
            }
            .glassButton()

            if !session.devices.isEmpty {
                deviceList
            }
            watchTest
        }
    }

    private var deviceList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Appareils").font(.headline)
            ForEach(session.devices) { device in
                Divider()
                Button { session.connect(device) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(device.name)
                            Text(device.note).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }

    private var watchTest: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Test de la montre").font(.headline)
            Button { session.runAutomaticTest() } label: {
                Label(session.testing ? "Test en cours…" : "Test automatique", systemImage: "wand.and.stars")
                    .frame(maxWidth: .infinity)
            }
            .prominentGlassButton()
            .disabled(!session.ready || session.testing)
            Text(session.ready
                 ? "Essaie les deux canaux (30 secondes au plus), puis écrit un bilan dans le Journal."
                 : "Disponible une fois la montre connectée.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            if !session.writable.isEmpty {
                Divider()
                Text("Envoi manuel").font(.subheadline.weight(.semibold))
                Toggle("Ajouter le tag 0x06", isOn: $includeTagSix)
                ForEach(session.writable, id: \.self) { uuid in
                    Button { session.sendLinkParams(to: uuid, includeTagSix: includeTagSix) } label: {
                        Label("Envoyer sur \(uuid)", systemImage: "paperplane").frame(maxWidth: .infinity)
                    }
                    .glassButton()
                    .disabled(session.testing)
                }
            }
        }
        .card()
    }
}

private struct HealthTab: View {
    @ObservedObject var session: DiagnosticSession

    private var results: [String] {
        session.linesOfThisLaunch.filter { $0.contains("Apple Santé :") }
    }

    var body: some View {
        Page(title: "Santé") {
            HeaderPanel(symbol: "heart.text.square",
                        title: "Apple Santé",
                        detail: "Teste seulement l'autorisation : aucune donnée n'est lue ni écrite.",
                        tint: .pink)
            Button { HealthCheck.run { session.log($0) } } label: {
                Label("Tester l'accès", systemImage: "heart").frame(maxWidth: .infinity)
            }
            .prominentGlassButton()
            if !results.isEmpty {
                LogCard(lines: results)
            }
        }
    }
}

private struct LogTab: View {
    @ObservedObject var session: DiagnosticSession
    /// What was last copied; the button says so until the journal changes.
    @State private var copiedLines: [String]?

    private var copied: Bool { copiedLines == session.lines }

    var body: some View {
        NavigationView {
            // The saved journal can be long: keep the newest lines in view.
            ScrollViewReader { proxy in
                ScrollView {
                    LogCard(lines: session.lines).padding()
                    Color.clear.frame(height: 1).id("end")
                }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: session.lines.count) { _ in proxy.scrollTo("end", anchor: .bottom) }
            }
            .safeAreaInset(edge: .bottom) { actions }
            .background(Backdrop())
            .navigationTitle("Journal")
        }
        .navigationViewStyle(.stack)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button {
                UIPasteboard.general.string = session.logText
                copiedLines = session.lines
            } label: {
                Label(copied ? "Copié" : "Copier le journal", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .frame(maxWidth: .infinity)
            }
            .prominentGlassButton()
            Button {
                session.clearLog()
                copiedLines = nil
            } label: {
                Label("Effacer", systemImage: "trash")
            }
            .glassButton()
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
}

private struct LogCard: View {
    let lines: [String]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .card()
    }
}
