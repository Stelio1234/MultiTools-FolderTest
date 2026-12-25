import SwiftUI

struct InstancesView: View {
    @EnvironmentObject private var store: InstanceStore
    @EnvironmentObject private var link: AmethystLink
    @EnvironmentObject private var router: Router
    @State private var importing = false
    @State private var playing: Instance?

    private var recent: Instance? { store.instances.max { ($0.lastOpened ?? .distantPast) < ($1.lastOpened ?? .distantPast) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Instances").font(.largeTitle.bold())
                            Text("ModDock by MultiTools").font(.subheadline).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Menu {
                            Button { router.showingCreate = true } label: { Label("New instance", systemImage: "plus") }
                            Button { importing = true } label: { Label("Open a modpack file", systemImage: "doc") }
                        } label: {
                            Image(systemName: "plus").font(.title3.bold()).frame(width: 48, height: 48)
                                .foregroundStyle(Theme.background).background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.radius))
                        }
                        .accessibilityLabel("Add an instance")
                    }
                    linkStatus
                    Divider().overlay(Theme.border)
                    if store.isBusy("create") {
                        HStack(spacing: 12) { ProgressView(); Text("Setting up...") }.padding(16).frame(maxWidth: .infinity, alignment: .leading).card()
                    }
                    if let recent { featured(recent) } else if !store.isBusy("create") { empty }
                    if store.instances.count > 1 {
                        Text("All instances").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.top, 4)
                        ForEach(store.instances.filter { $0.id != recent?.id }) { row($0) }
                    }
                }
                .padding(20)
            }
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { InstanceView(id: $0) }
            .sheet(isPresented: $importing) {
                DocumentPicker(mode: .modpack) { url in
                    importing = false
                    if let url { Task { await store.importPackFile(url) } }
                }
                .ignoresSafeArea()
            }
            .sheet(item: $playing) { PlayView(id: $0.id) }
        }
    }

    private var linkStatus: some View {
        Button { router.tab = .settings } label: {
            Label {
                Text(link.isLinked ? "Amethyst folder connected" : "Connect Amethyst's folder in Settings")
            } icon: {
                Image(systemName: link.isLinked ? "checkmark" : "exclamationmark.triangle.fill").foregroundStyle(link.isLinked ? Theme.accent : Theme.warning)
            }
            .font(.subheadline).foregroundStyle(Theme.secondary).frame(minHeight: 32)
        }
        .buttonStyle(.plain)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Make your first instance").font(.title2.bold())
            Text("Each one is its own Minecraft, with its own version, mods and worlds.").foregroundStyle(Theme.secondary)
            Button("New instance") { router.showingCreate = true }.buttonStyle(PrimaryButton())
            Button("Browse modpacks and mods") { router.tab = .discover }.buttonStyle(SecondaryButton())
        }
        .padding(20).card()
    }

    private func featured(_ item: Instance) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                InstanceArt(instance: item)
                CoverFade(color: Theme.surface)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.title2.bold()).lineLimit(2)
                    Text("\(item.versionLabel), \(item.modCount)").font(.subheadline)
                }
                .padding(.horizontal, 20)
            }
            .frame(height: 170)
            HStack(spacing: 12) {
                Button("Play") { playing = item }.buttonStyle(PrimaryButton())
                NavigationLink(value: item.id) { Text("Manage") }.buttonStyle(SecondaryButton())
            }
            .padding(20)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius)).card(border: Theme.accent)
    }

    private func row(_ item: Instance) -> some View {
        NavigationLink(value: item.id) {
            HStack(spacing: 14) {
                InstanceArt(instance: item, small: true).frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.headline).lineLimit(1)
                    Text("\(item.versionLabel), \(item.modCount)").font(.subheadline).foregroundStyle(Theme.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
            }
            .padding(12).card()
        }
        .buttonStyle(.plain)
    }
}

/// A pack's cover, or a simple block pattern in a color of its own.
struct InstanceArt: View {
    let instance: Instance
    var small = false
    var body: some View {
        if let art = (small ? instance.iconURL : nil) ?? instance.artURL ?? instance.iconURL {
            RemoteImage(url: art)
        } else {
            let seed = instance.slug.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
            Canvas { context, size in
                let cell = small ? size.width / 4 : 34
                let hue = Double(seed % 360) / 360
                for row in 0...Int(size.height / cell) {
                    for column in 0...Int(size.width / cell) {
                        let noise = Double((row * 73 + column * 151 + seed) * 2654435761 % 100) / 100
                        context.fill(Path(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell + 1, height: cell + 1)),
                                     with: .color(Color(hue: hue, saturation: 0.45, brightness: 0.28 + noise * 0.22)))
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }
}

struct CreateInstanceView: View {
    @EnvironmentObject private var store: InstanceStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var loader = Loader.fabric
    @State private var version = "1.21.1"
    @State private var versions = ["1.21.1"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("My world", text: $name) }
                Section {
                    Picker("Minecraft", selection: $version) { ForEach(versions, id: \.self) { Text($0) } }
                    Picker("Type", selection: $loader) { ForEach(Loader.allCases) { Text($0.title).tag($0) } }
                } footer: {
                    Text(loader == .vanilla ? "Plain Minecraft, with no mods." : loader == .fabric ? "Best choice for most mods." : "Runs Quilt mods and most Fabric mods.")
                }
                Section {
                    Button {
                        Task { if await store.create(name: name, gameVersion: version, loader: loader) != nil { dismiss() } }
                    } label: {
                        HStack { if store.isBusy("create") { ProgressView().tint(Theme.background) }; Text("Create") }
                    }
                    .buttonStyle(PrimaryButton()).disabled(store.isBusy("create"))
                    .listRowInsets(.init()).listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden).background(Theme.background)
            .navigationTitle("New instance").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { if let found = try? await Modrinth.releases(), !found.isEmpty { versions = found } }
            .alert("Couldn't create it", isPresented: .init(get: { store.failure != nil }, set: { if !$0 { store.failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(store.failure ?? "") }
        }
    }
}
