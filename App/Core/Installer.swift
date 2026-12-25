import Foundation
import ZIPFoundation

/// Works out everything one mod needs before anything is downloaded.
struct InstallPlan {
    struct Entry {
        let version: ProjectVersion
        /// The project that asked for it, or nil for the one the player picked.
        let neededBy: String?
        let isPinned: Bool
    }
    var entries: [Entry] = []
    var conflicts: [String] = []

    static func make(for projectID: String, version chosen: ProjectVersion? = nil, in instance: Instance) async throws -> InstallPlan {
        guard instance.loader != .vanilla else {
            throw AppError("\(instance.name) is plain Minecraft. Pick or make a Fabric instance to add mods.")
        }
        var plan = InstallPlan()
        var seen = Set(instance.mods.compactMap(\.projectID))
        seen.remove(projectID)
        var queue: [(project: String, pinned: String?, neededBy: String?)] = [(projectID, nil, nil)]

        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard seen.insert(next.project).inserted else { continue }
            var version = next.neededBy == nil ? chosen : nil
            var pinned = false
            // Fabric API only ever moves forward, so its newest version is the safe one.
            if let id = next.pinned, next.project != Modrinth.fabricAPI,
               let exact = try? await Modrinth.version(id), exact.supports(instance) {
                version = exact
                pinned = true
            }
            if version == nil { version = try await Modrinth.bestVersion(next.project, for: instance) }
            guard let version else {
                throw AppError(next.neededBy == nil
                    ? "There's no version of this for \(instance.versionLabel)."
                    : "This needs another mod that doesn't support \(instance.versionLabel).")
            }
            plan.entries.append(Entry(version: version, neededBy: next.neededBy, isPinned: pinned))
            for need in version.dependencies {
                var project = need.projectId
                if project == nil, let id = need.versionId { project = try? await Modrinth.version(id).projectId }
                guard let project else { continue }
                if need.dependencyType == "required" {
                    queue.append((project, need.versionId, next.project))
                } else if need.dependencyType == "incompatible",
                          let clash = instance.mods.first(where: { $0.projectID == project }) {
                    plan.conflicts.append(clash.title)
                }
            }
        }
        return plan
    }

    /// Adds names and icons, ready to save into an instance.
    func items() async throws -> [ModItem] {
        let projects = try await Modrinth.projects(entries.map(\.version.projectId))
        let byID = Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return try entries.map { entry in
            let project = byID[entry.version.projectId]
            return ModItem(projectID: entry.version.projectId, versionID: entry.version.id,
                           title: project?.title ?? entry.version.name,
                           versionNumber: entry.version.versionNumber, iconURL: project?.iconUrl,
                           file: try entry.version.remoteFile(in: "mods"),
                           pinnedBy: entry.isPinned ? [entry.neededBy].compactMap { $0 } : [])
        }
    }
}

enum Downloads {
    /// Downloads up to four files at a time, skipping ones already in the library.
    static func fetch(_ list: [RemoteFile], into folder: URL, progress: @escaping @Sendable (Double) async -> Void) async throws {
        let total = max(1, list.reduce(0) { $0 + max(1, $1.size) })
        var done = 0
        var waiting = list.makeIterator()
        try await withThrowingTaskGroup(of: Int.self) { group in
            func start(_ file: RemoteFile) {
                group.addTask {
                    let target = folder.appendingPathComponent(file.path)
                    let ready = FileManager.default.fileExists(atPath: target.path)
                        && (try? Network.sha512(of: target)) == file.sha512.lowercased()
                    if !ready { try await Network.download(file, to: target) }
                    return max(1, file.size)
                }
            }
            for _ in 0..<4 { if let file = waiting.next() { start(file) } }
            while let size = try await group.next() {
                done += size
                await progress(Double(done) / Double(total))
                if let file = waiting.next() { start(file) }
            }
        }
    }
}

/// Reads and writes .mrpack files, the modpack format Modrinth uses.
struct PackIndex: Codable {
    struct Environment: Codable { var client: String?; var server: String? }
    struct File: Codable {
        var path: String
        var hashes: [String: String]
        var env: Environment?
        var downloads: [String]
        var fileSize: Int
    }
    var formatVersion: Int
    var game: String
    var versionId: String
    var name: String
    var files: [File]
    var dependencies: [String: String]

    /// The only sites the format allows downloads from.
    static let allowedHosts: Set<String> = ["cdn.modrinth.com", "github.com", "raw.githubusercontent.com", "gitlab.com"]

    func loader() throws -> (Loader, String?) {
        if let version = dependencies["fabric-loader"] { return (.fabric, version) }
        if let version = dependencies["quilt-loader"] { return (.quilt, version) }
        if dependencies["forge"] != nil || dependencies["neoforge"] != nil {
            throw AppError("\(name) uses Forge, which isn't supported yet. Look for a Fabric version.")
        }
        return (.vanilla, nil)
    }

    /// Files this device needs, checked for safe paths and allowed sites.
    func clientFiles() throws -> [RemoteFile] {
        try files.filter { $0.env?.client != "unsupported" }.map { file in
            let link = file.downloads.first { link in
                guard let url = URL(string: link), url.scheme == "https", let host = url.host else { return false }
                return Self.allowedHosts.contains(host)
            }
            guard let link, let sha1 = file.hashes["sha1"], let sha512 = file.hashes["sha512"] else {
                throw AppError("\(name) has a file from a site that isn't allowed, so it was stopped.")
            }
            return RemoteFile(path: try SafePath.check(file.path), url: link, sha1: sha1, sha512: sha512, size: file.fileSize)
        }
    }

    /// Modrinth links look like /data/<project>/versions/<version>/<file>.
    static func ids(from link: String) -> (project: String, version: String)? {
        guard let url = URL(string: link), url.host == "cdn.modrinth.com" else { return nil }
        let parts = url.pathComponents
        guard parts.count >= 6, parts[1] == "data", parts[3] == "versions" else { return nil }
        return (parts[2], parts[4])
    }
}

enum PackFile {
    /// Unpacks a pack and returns its index, with its settings merged into `overrides`.
    static func open(_ url: URL, overrides: URL) throws -> PackIndex {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: work) }
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        do { try files.unzipItem(at: url, to: work) } catch { throw AppError("That modpack file couldn't be opened.") }
        guard let data = try? Data(contentsOf: work.appendingPathComponent("modrinth.index.json")),
              let index = try? JSONDecoder().decode(PackIndex.self, from: data), index.game == "minecraft" else {
            throw AppError("That isn't a Modrinth modpack.")
        }
        // Client settings win over shared ones, so they're copied first.
        for name in ["client-overrides", "overrides"] {
            try AmethystSync(base: overrides).copyMissing(from: work.appendingPathComponent(name), to: overrides)
        }
        return index
    }

    static func export(_ instance: Instance, library: URL) throws -> URL {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: work) }
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        var needs = ["minecraft": instance.gameVersion]
        if let version = instance.loaderVersion { needs["\(instance.loader.rawValue)-loader"] = version }
        let list = instance.mods.filter(\.isEnabled).map(\.file) + instance.extraFiles
        let index = PackIndex(formatVersion: 1, game: "minecraft", versionId: "1.0.0", name: instance.name, files: list.map {
            .init(path: $0.path, hashes: ["sha1": $0.sha1, "sha512": $0.sha512], env: nil, downloads: [$0.url], fileSize: $0.size)
        }, dependencies: needs)
        try JSONEncoder().encode(index).write(to: work.appendingPathComponent("modrinth.index.json"))
        let settings = library.appendingPathComponent("overrides")
        if files.fileExists(atPath: settings.path) {
            try files.copyItem(at: settings, to: work.appendingPathComponent("overrides"))
        }
        let result = files.temporaryDirectory.appendingPathComponent("\(instance.slug).mrpack")
        if files.fileExists(atPath: result.path) { try files.removeItem(at: result) }
        try files.zipItem(at: work, to: result, shouldKeepParent: false, compressionMethod: .deflate)
        return result
    }
}
