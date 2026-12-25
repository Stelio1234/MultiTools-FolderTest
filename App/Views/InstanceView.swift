import SwiftUI

struct InstanceView: View {
    let id: UUID
    @EnvironmentObject private var store: InstanceStore
    @EnvironmentObject private var link: AmethystLink
    @EnvironmentObject private var router: Router
    @Environment(\.dismiss) private var dismiss
    @State private var playing = false
    @State private var renaming = false
    @State private var deleting = false
    @State private var name = ""
    @State private var shared: SharedFile?

    struct SharedFile: Identifiable { let url: URL; var id: String { url.path } }

    var body: some View {
        Group { if let instance = store.instance(id) { page(instance) } else { Color.clear } }
            .background(Theme.background).toolbar(.hidden, for: .navigationBar)
            .task { await store.checkForUpdates(id) }
    }

    private func page(_ instance: Instance) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ZStack(alignment: .bottomLeading) {
                    InstanceArt(instance: instance)
                    CoverFade()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(instance.name).font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.7)
                        Text("\(instance.versionLabel), \(instance.modCount)").font(.subheadline)
                    }
                    .padding(.horizontal, 20)
                }
                .frame(height: 260)
                VStack(alignment: .leading, spacing: 16) {
                    Button("Open in Amethyst") { playing = true }.buttonStyle(PrimaryButton())
                    if store.isBusy(id.uuidString) { ProgressView(value: store.jobs[id.uuidString] ?? 0) }
                    updateCard(instance)
                    Divider().overlay(Theme.border)
                    if instance.loader == .vanilla {
                        Text("This is plain Minecraft, so it doesn't use mods.").foregroundStyle(Theme.secondary)
                    } else { mods(instance) }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 24)
        }
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .top) { topBar(instance) }
        .sheet(isPresented: $playing) { PlayView(id: id) }
        .sheet(item: $shared) { ShareSheet(url: $0.url) }
        .alert("Rename instance", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") {
                let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { store.change(id) { $0.name = clean } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \(instance.name)?", isPresented: $deleting, titleVisibility: .visible) {
            if link.isLinked && instance.lastOpened != nil {
                Button("Delete here and in Amethyst, with its worlds", role: .destructive) { remove(instance, everywhere: true) }
            }
            Button("Delete from ModDock only", role: .destructive) { remove(instance, everywhere: false) }
        } message: {
            Text(instance.lastOpened == nil ? "This can't be undone." : "Deleting it in Amethyst also deletes the worlds you made in it. This can't be undone.")
        }
    }

    private func remove(_ instance: Instance, everywhere: Bool) {
        Task {
            await store.delete(instance, from: link, alsoInAmethyst: everywhere)
            if store.instance(id) == nil { dismiss() }
        }
    }

    private func topBar(_ instance: Instance) -> some View {
        HStack {
            Button { dismiss() } label: { barIcon("chevron.left") }.accessibilityLabel("Back")
            Spacer()
            Menu {
                Button { name = instance.name; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                Button {
                    do { shared = .init(url: try PackFile.export(instance, library: store.library(instance))) }
                    catch { store.failure = error.localizedDescription }
                } label: { Label("Share as a modpack", systemImage: "square.and.arrow.up") }
                Button(role: .destructive) { deleting = true } label: { Label("Delete", systemImage: "trash") }
            } label: { barIcon("ellipsis") }.accessibilityLabel("More")
        }
        .buttonStyle(.plain).padding(.horizontal, 16).padding(.top, 4)
    }

    private func barIcon(_ name: String) -> some View {
        Image(systemName: name).font(.headline).foregroundStyle(.white).frame(width: 44, height: 44)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.borderStrong))
    }

    @ViewBuilder private func updateCard(_ instance: Instance) -> some View {
        let count = store.updates[id]?.count ?? 0
        if count > 0 || instance.beforeUpdate != nil {
            HStack {
                Text(count > 0 ? "\(count) \(count == 1 ? "update" : "updates") available" : "Updated recently").font(.subheadline).foregroundStyle(count > 0 ? Theme.warning : Theme.secondary)
                Spacer()
                if count > 0 { Button("Update all") { Task { await store.applyUpdates(id) } }.buttonStyle(SecondaryButton(fills: false)) }
                else { Button("Undo update") { Task { await store.undoUpdate(id) } }.buttonStyle(SecondaryButton(fills: false)) }
            }
            .disabled(store.isBusy(id.uuidString))
        }
    }

    @ViewBuilder private func mods(_ instance: Instance) -> some View {
        HStack {
            Text("Mods").font(.title3.bold())
            Spacer()
            Button("Add mods") { store.targetID = id; router.tab = .discover }.buttonStyle(SecondaryButton(fills: false))
        }
        if instance.mods.isEmpty {
            Text("No mods yet. Tap Add mods to find some.").foregroundStyle(Theme.secondary)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(instance.mods) { mod in
                    if mod.id != instance.mods.first?.id { Divider().overlay(Theme.border) }
                    HStack(spacing: 12) {
                        ProjectIcon(url: mod.iconURL, size: 48).opacity(mod.isEnabled ? 1 : 0.45)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(mod.title).font(.headline).lineLimit(2).foregroundStyle(mod.isEnabled ? .white : Theme.secondary)
                            let update = store.updates[id]?[mod.file.sha1] != nil
                            Text(!mod.isEnabled ? "Turned off" : update ? "Update available" : mod.versionNumber.isEmpty ? "From the modpack" : mod.versionNumber)
                                .font(.subheadline).lineLimit(1).foregroundStyle(mod.isEnabled && update ? Theme.warning : Theme.secondary)
                        }
                        Spacer(minLength: 0)
                        Toggle("\(mod.title) enabled", isOn: .init(get: { mod.isEnabled }, set: { store.setEnabled(mod, $0, in: id) })).labelsHidden()
                        Menu {
                            Button(role: .destructive) { store.removeMod(mod, from: id) } label: { Label("Remove", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.secondary).frame(width: 32, height: 44) }
                            .accessibilityLabel("Options for \(mod.title)")
                    }
                    .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 14).card()
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { .init(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Copies the instance into Amethyst, then opens it.
struct PlayView: View {
    let id: UUID
    @EnvironmentObject private var store: InstanceStore
    @EnvironmentObject private var link: AmethystLink
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var isReady = false
    @State private var saving: URL?
    @State private var saved = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let instance = store.instance(id) {
                        if link.isLinked { linked(instance) } else { byHand(instance) }
                        if let problem { Text(problem).font(.subheadline).foregroundStyle(Theme.error) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .background(Theme.surface)
            .navigationTitle(store.instance(id)?.name ?? "").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .sheet(isPresented: .init(get: { saving != nil }, set: { if !$0 { saving = nil } })) {
            if let url = saving {
                DocumentPicker(mode: .save(url)) { result in
                    saving = nil
                    if result != nil { saved = true }
                }
                .ignoresSafeArea()
            }
        }
    }

    @ViewBuilder private func linked(_ instance: Instance) -> some View {
        if isReady {
            Label("Ready to play", systemImage: "checkmark.circle.fill").font(.title3.bold()).foregroundStyle(Theme.accent)
            Text("\(instance.name) is selected in Amethyst. Press Play there. StikDebug may open first to turn on JIT.").foregroundStyle(Theme.secondary)
            openButton
        } else {
            Text("Is Amethyst closed?").font(.title3.bold())
            Text("Swipe it away in the app switcher first. If it's still open, it can miss the new instance.").foregroundStyle(Theme.secondary)
            Button {
                problem = nil
                Task {
                    isReady = await store.send(id, to: link)
                    if !isReady { problem = store.failure; store.failure = nil }
                }
            } label: { Text(store.isBusy(id.uuidString) ? "Copying..." : "It's closed, set it up") }
                .buttonStyle(PrimaryButton()).disabled(store.isBusy(id.uuidString))
        }
    }

    @ViewBuilder private func byHand(_ instance: Instance) -> some View {
        Text("Amethyst's folder isn't connected").font(.title3.bold())
        Text("Connect it in Settings to do this in one tap. Until then, you can add the instance by hand:").foregroundStyle(Theme.secondary)
        step(1, "Save the instance into On My iPhone > Amethyst > instances > default.")
        Button(saved ? "Saved. Save again" : "Save the instance folder") {
            do { saving = try store.folderForSaving(instance) } catch { problem = error.localizedDescription }
        }
        .buttonStyle(SecondaryButton())
        step(2, instance.loader == .vanilla ? "In Amethyst, make a new profile for Minecraft \(instance.gameVersion)."
             : "In Amethyst, make a new \(instance.loader.title) profile for Minecraft \(instance.gameVersion)\(instance.loaderVersion.map { ", loader \($0)" } ?? "").")
        step(3, "Set the profile's game directory to ./\(instance.slug)")
        Button("Copy the game directory") { UIPasteboard.general.string = "./\(instance.slug)" }.buttonStyle(SecondaryButton())
        openButton
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) { Text("\(number)").font(.headline).foregroundStyle(Theme.accent); Text(text) }
    }

    private var openButton: some View {
        Button("Open Amethyst") {
            openURL(URL(string: "amethyst://")!) { if !$0 { problem = "Couldn't open Amethyst. Open it from your Home Screen." } }
        }
        .buttonStyle(PrimaryButton())
    }
}
