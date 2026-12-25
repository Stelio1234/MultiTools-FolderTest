import Foundation

/// Reads and writes Amethyst's game folder. Layout matches Amethyst's own modpack installer.
struct AmethystSync {
    static let profileFile = "launcher_profiles.json"
    static let backupFile = "launcher_profiles.before-moddock.json"

    let base: URL
    private var files: FileManager { .default }

    /// Accepts Amethyst's main folder, its "instances" folder, or one game folder.
    static func gameFolders(in picked: URL) throws -> [URL] {
        let files = FileManager.default
        func isGame(_ url: URL) -> Bool { files.fileExists(atPath: url.appendingPathComponent(profileFile).path) }
        if isGame(picked) { return [picked] }
        let nested = picked.appendingPathComponent("instances", isDirectory: true)
        let parent = files.fileExists(atPath: nested.path) ? nested : picked
        let found = ((try? files.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? [])
            .filter(isGame).sorted { $0.lastPathComponent < $1.lastPathComponent }
        if found.isEmpty {
            throw AppError("That isn't Amethyst's folder, or Amethyst hasn't been opened yet. Open Amethyst once, then pick its folder.")
        }
        return found
    }

    /// Puts an instance in Amethyst and selects it. Returns what was written, as path to SHA-1.
    func write(_ instance: Instance, library: URL) throws -> [String: String] {
        // Read the profile file first: if it's unreadable, nothing is changed.
        var json = try readProfiles()
        let game = base.appendingPathComponent("custom_gamedir/\(instance.slug)", isDirectory: true)
        try files.createDirectory(at: game.appendingPathComponent("mods"), withIntermediateDirectories: true)

        if instance.loader != .vanilla {
            let folder = base.appendingPathComponent("versions/\(instance.launchVersion)", isDirectory: true)
            let target = folder.appendingPathComponent("\(instance.launchVersion).json")
            if !files.fileExists(atPath: target.path) {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data(contentsOf: library.appendingPathComponent("version.json")).write(to: target)
            }
        }

        var written: [String: String] = [:]
        var wanted: [(from: String, to: String, sha1: String)] = instance.mods.map { ($0.file.path, $0.installedPath, $0.file.sha1) }
        wanted += instance.extraFiles.map { ($0.path, $0.path, $0.sha1) }
        let keep = Set(wanted.map(\.to))
        for old in instance.synced.keys where !keep.contains(old) {
            let url = game.appendingPathComponent(try SafePath.check(old))
            if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
        }
        for item in wanted {
            let target = game.appendingPathComponent(try SafePath.check(item.to))
            if instance.synced[item.to] != item.sha1 || !files.fileExists(atPath: target.path) {
                try copy(library.appendingPathComponent("files/\(item.from)"), to: target)
            }
            written[item.to] = item.sha1
        }
        try copyMissing(from: library.appendingPathComponent("overrides"), to: game)

        try saveProfile(for: instance, in: &json)
        return written
    }

    /// Removes the profile, and the game folder too when asked. Worlds live in that folder.
    func remove(_ instance: Instance, deleteFiles: Bool) throws {
        var json = try readProfiles()
        var profiles = json["profiles"] as? [String: Any] ?? [:]
        let ours = profiles.filter { gameDir(of: $0.value) == instance.gameDir }.map(\.key)
        if !ours.isEmpty {
            ours.forEach { profiles[$0] = nil }
            json["profiles"] = profiles
            if let selected = json["selectedProfile"] as? String, ours.contains(selected) {
                json["selectedProfile"] = profiles.keys.sorted().first ?? "(Default)"
            }
            try writeProfiles(json)
        }
        let game = base.appendingPathComponent("custom_gamedir/\(instance.slug)")
        if deleteFiles, files.fileExists(atPath: game.path) { try files.removeItem(at: game) }
    }

    // MARK: - Profiles

    private func gameDir(of profile: Any) -> String? { (profile as? [String: Any])?["gameDir"] as? String }

    private func readProfiles() throws -> [String: Any] {
        let data = try Data(contentsOf: base.appendingPathComponent(Self.profileFile))
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["profiles"] is [String: Any] else {
            throw AppError("Amethyst's profile file looks different than expected, so nothing was changed.")
        }
        return json
    }

    private func writeProfiles(_ json: [String: Any]) throws {
        let backup = base.appendingPathComponent(Self.backupFile)
        let target = base.appendingPathComponent(Self.profileFile)
        if !files.fileExists(atPath: backup.path) { try files.copyItem(at: target, to: backup) }
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: target)
    }

    private func saveProfile(for instance: Instance, in json: inout [String: Any]) throws {
        var profiles = json["profiles"] as? [String: Any] ?? [:]
        let existing = profiles.first { gameDir(of: $0.value) == instance.gameDir }
        // Keep settings the player changed in Amethyst, such as controls or the renderer.
        var profile = existing?.value as? [String: Any] ?? [:]
        if let key = existing?.key { profiles[key] = nil }

        var name = instance.name
        var number = 2
        while profiles[name] != nil {
            name = "\(instance.name) \(number)"
            number += 1
        }
        profile["name"] = name
        profile["gameDir"] = instance.gameDir
        profile["lastVersionId"] = instance.launchVersion
        if profile["icon"] == nil, let icon = instance.iconURL { profile["icon"] = icon }
        profiles[name] = profile
        json["profiles"] = profiles
        json["selectedProfile"] = name
        try writeProfiles(json)
    }

    // MARK: - Copying

    private func copy(_ source: URL, to target: URL) throws {
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
        try files.copyItem(at: source, to: target)
    }

    /// Copies a pack's settings, but never over a file the player already has.
    func copyMissing(from source: URL, to target: URL) throws {
        guard let paths = files.enumerator(atPath: source.path) else { return }
        for case let path as String in paths {
            let from = source.appendingPathComponent(path)
            var isFolder: ObjCBool = false
            guard files.fileExists(atPath: from.path, isDirectory: &isFolder), !isFolder.boolValue else { continue }
            let to = target.appendingPathComponent(path)
            if !files.fileExists(atPath: to.path) { try copy(from, to: to) }
        }
    }
}
