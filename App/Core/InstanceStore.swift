import Foundation

@MainActor
final class InstanceStore: ObservableObject {
    struct Conflict: Identifiable {
        let id = UUID()
        let projectID: String
        let title: String
        let version: ProjectVersion?
        let instanceID: UUID
        let clashes: [String]
    }

    @Published private(set) var instances: [Instance] = []
    /// Progress from 0 to 1, by project ID or instance ID.
    @Published private(set) var jobs: [String: Double] = [:]
    @Published var targetID: UUID? { didSet { UserDefaults.standard.set(targetID?.uuidString, forKey: "targetInstance") } }
    @Published var notice: String?
    @Published var failure: String?
    @Published var conflict: Conflict?
    @Published private(set) var updates: [UUID: [String: ProjectVersion]] = [:]

    let root: URL
    private let files = FileManager.default

    init(root: URL? = nil) {
        self.root = root ?? URL.applicationSupportDirectory.appendingPathComponent("ModDock", isDirectory: true)
        try? files.createDirectory(at: self.root, withIntermediateDirectories: true)
        // Mods can be downloaded again, so they don't need to fill up iCloud backups.
        var folder = self.root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        let list = self.root.appendingPathComponent("instances.json")
        if let data = try? Data(contentsOf: list) {
            do { instances = try JSONDecoder().decode([Instance].self, from: data) } catch {
                // Keep the unreadable file so nothing is lost.
                try? files.moveItem(at: list, to: self.root.appendingPathComponent("instances-damaged-\(Int(Date().timeIntervalSince1970)).json"))
                failure = "Your instance list couldn't be read. A copy was kept."
            }
        }
        targetID = UserDefaults.standard.string(forKey: "targetInstance").flatMap(UUID.init)
        if target == nil { targetID = instances.first?.id }
    }

    var target: Instance? { instances.first { $0.id == targetID } }
    func instance(_ id: UUID) -> Instance? { instances.first { $0.id == id } }
    func library(_ instance: Instance) -> URL { root.appendingPathComponent(instance.slug, isDirectory: true) }
    func isBusy(_ key: String) -> Bool { jobs[key] != nil }

    // MARK: - Instances

    @discardableResult
    func create(name: String, gameVersion: String, loader: Loader) async -> Instance? {
        await run("create") {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            var made = Instance(name: clean.isEmpty ? "New instance" : clean, slug: Instance.makeSlug(clean),
                                gameVersion: gameVersion, loader: loader, launchVersion: gameVersion)
            try await self.addLoader(to: &made, version: nil)
            self.add(made)
            return made
        }
    }

    private func addLoader(to instance: inout Instance, version: String?) async throws {
        let folder = library(instance)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        guard instance.loader != .vanilla else { return }
        let info = try await LoaderMeta.fetch(instance.loader, gameVersion: instance.gameVersion, version: version)
        instance.loaderVersion = info.version
        instance.launchVersion = info.id
        try info.json.write(to: folder.appendingPathComponent("version.json"))
    }

    private func add(_ instance: Instance) {
        instances.insert(instance, at: 0)
        targetID = instance.id
        save()
    }

    func change(_ id: UUID, _ edit: (inout Instance) -> Void) {
        guard let index = instances.firstIndex(where: { $0.id == id }) else { return }
        edit(&instances[index])
        save()
    }

    func delete(_ instance: Instance, from link: AmethystLink, alsoInAmethyst: Bool) async {
        await run(instance.id.uuidString) {
            if alsoInAmethyst { try await link.perform { try $0.remove(instance, deleteFiles: true) } }
            self.instances.removeAll { $0.id == instance.id }
            if self.targetID == instance.id { self.targetID = self.instances.first?.id }
            try? self.files.removeItem(at: self.library(instance))
            self.save()
        }
    }

    private func save() {
        do {
            try JSONEncoder().encode(instances).write(to: root.appendingPathComponent("instances.json"), options: .atomic)
        } catch { failure = "Your instances couldn't be saved. Check that your iPhone has free space." }
    }

    // MARK: - Mods

    func install(_ projectID: String, title: String, version: ProjectVersion? = nil, into id: UUID, ignoringConflicts: Bool = false) async {
        guard let instance = instance(id) else { return }
        await run(projectID) {
            let plan = try await InstallPlan.make(for: projectID, version: version, in: instance)
            if !plan.conflicts.isEmpty && !ignoringConflicts {
                self.conflict = Conflict(projectID: projectID, title: title, version: version, instanceID: id, clashes: plan.conflicts)
                return
            }
            let items = try await plan.items()
            try await Downloads.fetch(items.map(\.file), into: self.library(instance).appendingPathComponent("files")) { value in
                await self.setProgress(projectID, value)
            }
            self.change(id) { edited in
                for item in items {
                    if let old = edited.mods.firstIndex(where: { $0.projectID == item.projectID }) { edited.mods[old] = item }
                    else { edited.mods.append(item) }
                }
            }
            let extras = items.filter { $0.projectID != projectID }.map(\.title)
            if !extras.isEmpty {
                self.notice = "\(extras.formatted(.list(type: .and))) \(extras.count == 1 ? "was" : "were") added too, because \(title) needs \(extras.count == 1 ? "it" : "them")."
            }
        }
    }

    func setEnabled(_ mod: ModItem, _ enabled: Bool, in id: UUID) {
        change(id) { edited in
            if let index = edited.mods.firstIndex(where: { $0.id == mod.id }) { edited.mods[index].isEnabled = enabled }
        }
    }

    func removeMod(_ mod: ModItem, from id: UUID) {
        guard let instance = instance(id) else { return }
        change(id) { $0.mods.removeAll { $0.id == mod.id } }
        updates[id]?[mod.file.sha1] = nil
        try? files.removeItem(at: library(instance).appendingPathComponent("files/\(mod.file.path)"))
    }

    // MARK: - Updates

    /// Mods held at one version by another mod aren't offered an update of their own.
    static func canUpdate(_ mod: ModItem, in instance: Instance) -> Bool {
        guard mod.projectID != nil else { return false }
        let installed = Set(instance.mods.compactMap(\.projectID))
        return installed.isDisjoint(with: mod.pinnedBy)
    }

    func checkForUpdates(_ id: UUID) async {
        guard let instance = instance(id), instance.loader != .vanilla else { return }
        let mods = instance.mods.filter { Self.canUpdate($0, in: instance) }
        guard !mods.isEmpty else { return }
        // A failed check stays quiet, since the player didn't ask for it.
        guard let found = try? await Modrinth.updates(for: mods, in: instance) else { return }
        updates[id] = found.filter { hash, version in
            mods.contains { $0.file.sha1 == hash && $0.versionID != version.id && version.versionType == "release" }
        }
    }

    func applyUpdates(_ id: UUID) async {
        guard let instance = instance(id), let found = updates[id], !found.isEmpty else { return }
        await run(id.uuidString) {
            var mods = instance.mods
            var added: [String] = []
            for (hash, version) in found {
                guard let index = mods.firstIndex(where: { $0.file.sha1 == hash }) else { continue }
                mods[index].file = try version.remoteFile(in: "mods")
                mods[index].versionID = version.id
                mods[index].versionNumber = version.versionNumber
                // A new version can need new mods, or a different exact version of one.
                for need in version.dependencies where need.dependencyType == "required" {
                    guard let project = need.projectId else { continue }
                    if let held = mods.firstIndex(where: { $0.projectID == project }) {
                        guard let exact = need.versionId, exact != mods[held].versionID,
                              mods[held].pinnedBy.contains(version.projectId) else { continue }
                        let wanted = try await Modrinth.version(exact)
                        mods[held].file = try wanted.remoteFile(in: "mods")
                        mods[held].versionID = wanted.id
                        mods[held].versionNumber = wanted.versionNumber
                    } else {
                        var preview = instance
                        preview.mods = mods
                        let items = try await InstallPlan.make(for: project, in: preview).items()
                        added += items.map(\.title)
                        mods += items
                    }
                }
            }
            let final = mods
            try await Downloads.fetch(final.map(\.file), into: self.library(instance).appendingPathComponent("files")) { value in
                await self.setProgress(id.uuidString, value)
            }
            self.change(id) { edited in
                edited.beforeUpdate = instance.mods
                edited.mods = final
            }
            self.updates[id] = nil
            self.notice = "Updated \(found.count) \(found.count == 1 ? "mod" : "mods"). You can undo this if something breaks."
        }
    }

    func undoUpdate(_ id: UUID) async {
        guard let instance = instance(id), let old = instance.beforeUpdate else { return }
        await run(id.uuidString) {
            try await Downloads.fetch(old.map(\.file), into: self.library(instance).appendingPathComponent("files")) { value in
                await self.setProgress(id.uuidString, value)
            }
            self.change(id) { edited in
                edited.mods = old
                edited.beforeUpdate = nil
            }
            self.notice = "Went back to the versions from before the update."
        }
    }

    // MARK: - Modpacks

    func installPack(_ project: Project, version: ProjectVersion) async {
        await run(project.id) {
            let file = try version.remoteFile(in: "pack")
            let download = self.files.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mrpack")
            defer { try? self.files.removeItem(at: download) }
            try await Network.download(file, to: download)
            let made = try await self.importPack(download, job: project.id)
            self.change(made.id) {
                $0.iconURL = project.iconUrl
                $0.artURL = project.pictures.first?.best
            }
            self.notice = "\(made.name) is ready in Instances."
        }
    }

    func importPackFile(_ url: URL) async {
        await run("create") {
            let made = try await self.importPack(url, job: "create")
            self.notice = "\(made.name) is ready."
        }
    }

    private func importPack(_ url: URL, job: String) async throws -> Instance {
        let slug = Instance.makeSlug(url.deletingPathExtension().lastPathComponent)
        let folder = root.appendingPathComponent(slug, isDirectory: true)
        do {
            let index = try await Task.detached { try PackFile.open(url, overrides: folder.appendingPathComponent("overrides")) }.value
            guard let game = index.dependencies["minecraft"] else { throw AppError("That modpack doesn't say which Minecraft it needs.") }
            let (loader, loaderVersion) = try index.loader()
            var made = Instance(name: index.name, slug: slug, gameVersion: game, loader: loader, launchVersion: game)
            try await addLoader(to: &made, version: loaderVersion)

            let list = try index.clientFiles()
            try await Downloads.fetch(list, into: folder.appendingPathComponent("files")) { value in
                await self.setProgress(job, value)
            }
            let mods = list.filter { $0.path.hasPrefix("mods/") && $0.path.hasSuffix(".jar") }
            let ids = mods.compactMap { PackIndex.ids(from: $0.url)?.project }
            // Names and icons are nice to have, so the pack still installs without them.
            let projects = (try? await Modrinth.projects(Array(Set(ids)))) ?? []
            let byID = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            made.mods = mods.map { file in
                let ids = PackIndex.ids(from: file.url)
                let project = ids.flatMap { byID[$0.project] }
                let name = (file.path as NSString).lastPathComponent
                return ModItem(projectID: ids?.project, versionID: ids?.version, title: project?.title ?? name,
                               versionNumber: "", iconURL: project?.iconUrl, file: file)
            }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            made.extraFiles = list.filter { file in !mods.contains(file) }
            add(made)
            return made
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    // MARK: - Amethyst

    /// Copies an instance into Amethyst and selects it there.
    func send(_ id: UUID, to link: AmethystLink) async -> Bool {
        guard let instance = instance(id) else { return false }
        let library = library(instance)
        let written = await run(id.uuidString) {
            try await link.perform { try $0.write(instance, library: library) }
        }
        guard let written else { return false }
        change(id) {
            $0.synced = written
            $0.lastOpened = Date()
        }
        return true
    }

    /// Builds a plain folder to save into Amethyst by hand, for when iOS won't share the folder.
    func folderForSaving(_ instance: Instance) throws -> URL {
        let target = files.temporaryDirectory.appendingPathComponent(instance.slug, isDirectory: true)
        if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
        try files.createDirectory(at: target.appendingPathComponent("mods"), withIntermediateDirectories: true)
        let library = library(instance)
        let list = instance.mods.map { ($0.file.path, $0.installedPath) } + instance.extraFiles.map { ($0.path, $0.path) }
        for (from, to) in list {
            let destination = target.appendingPathComponent(try SafePath.check(to))
            try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: library.appendingPathComponent("files/\(from)"), to: destination)
        }
        try AmethystSync(base: target).copyMissing(from: library.appendingPathComponent("overrides"), to: target)
        return target
    }

    // MARK: - Helpers

    private func setProgress(_ key: String, _ value: Double) {
        if jobs[key] != nil { jobs[key] = value }
    }

    @discardableResult
    private func run<T>(_ key: String, _ work: () async throws -> T) async -> T? {
        guard jobs[key] == nil else { return nil }
        jobs[key] = 0
        defer { jobs[key] = nil }
        do { return try await work() } catch {
            failure = error is URLError ? "Couldn't reach the internet. Check your connection and try again." : error.localizedDescription
            return nil
        }
    }
}
