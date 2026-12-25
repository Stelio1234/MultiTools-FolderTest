import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var link: AmethystLink
    @AppStorage("modSource") private var source = ModSource.modrinth
    @State private var picking = false
    @State private var stuck = false

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
    private var hasStikDebug: Bool {
        ["stikjit://", "stikdebug://"].contains { UIApplication.shared.canOpenURL(URL(string: $0)!) }
    }
    private var hasAmethyst: Bool { UIApplication.shared.canOpenURL(URL(string: "amethyst://")!) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    status("Amethyst installed", hasAmethyst)
                    status("Folder connected", link.isLinked)
                    if link.folders.count > 1 {
                        Picker("Game folder", selection: $link.folder) { ForEach(link.folders, id: \.self) { Text($0) } }
                    }
                    Button(link.isLinked ? "Pick a different folder" : "Pick Amethyst's folder") { picking = true }
                    if link.isLinked { Button("Disconnect", role: .destructive) { link.unlink() } }
                    if let problem = link.problem { Text(problem).font(.subheadline).foregroundStyle(Theme.error) }
                } header: { Text("Amethyst") } footer: {
                    Text("Go to On My iPhone > Amethyst, open that folder, then tap Open. If you have more than one game folder, pick the one selected in Amethyst.")
                }
                if let signed = Signing.mismatch {
                    Section("Why Open may not work") {
                        Text("This app was signed as \(signed), but its bundle ID is \(Bundle.main.bundleIdentifier ?? ""). iOS won't share folders when those don't match.")
                        Text("To fix it, install ModDock again with your signing app set to use the profile's bundle ID. You can still add instances by hand from the Play screen.").foregroundStyle(Theme.secondary)
                    }
                } else {
                    Section {
                        DisclosureGroup("Open button does nothing?", isExpanded: $stuck) {
                            Text("This usually means the app was signed under a different bundle ID. Reinstall ModDock with SideStore or AltStore, or turn on \"use profile's bundle ID\" in your signing app.").foregroundStyle(Theme.secondary)
                        }
                    }
                }
                Section {
                    status("StikDebug installed", hasStikDebug)
                    Text("Amethyst asks StikDebug to turn on JIT by itself when you press Play. StikDebug needs its pairing file and its VPN turned on.").font(.subheadline).foregroundStyle(Theme.secondary)
                    Link("StikDebug setup guide", destination: URL(string: "https://github.com/StikDebug/StikDebug")!)
                } header: { Text("JIT") }
                Section {
                    Picker("Get mods from", selection: $source) { ForEach(ModSource.allCases) { Text($0.rawValue).tag($0) } }
                } header: { Text("Mods") } footer: { Text(source.note) }
                Section {
                    LabeledContent("Version", value: version)
                    Link("MultiTools", destination: URL(string: "https://themultitools.xyz")!)
                    NavigationLink("Credits") { CreditsView() }
                } header: { Text("About") } footer: {
                    Text("Not made by or connected to Mojang, Microsoft, Modrinth, CurseForge or Amethyst.")
                }
            }
            .scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Settings")
            .sheet(isPresented: $picking) {
                DocumentPicker(mode: .folder) { url in
                    picking = false
                    if let url { try? link.link(url) }
                }
                .ignoresSafeArea()
            }
        }
    }

    private func status(_ title: String, _ good: Bool) -> some View {
        LabeledContent(title) {
            Image(systemName: good ? "checkmark.circle.fill" : "xmark.circle").foregroundStyle(good ? Theme.accent : Theme.secondary)
                .accessibilityLabel(good ? "Yes" : "No")
        }
    }
}

struct CreditsView: View {
    var body: some View {
        Form {
            Section("Open source used in this app") {
                Text("ZIPFoundation, MIT, Thomas Zoechling")
                Text("Marked, MIT, Christopher Jeffrey and MarkedJS")
                Text("DOMPurify, Apache 2.0 or MPL 2.0, Cure53")
            }
            Section("Data") { Text("Mods, pictures and descriptions come from Modrinth and belong to their creators.") }
        }
        .scrollContentBackground(.hidden).background(Theme.background).navigationTitle("Credits")
    }
}
