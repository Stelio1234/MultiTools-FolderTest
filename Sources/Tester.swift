import CryptoKit
import Foundation

/// One line in the on-screen report.
struct StepResult: Identifiable {
    let id = UUID()
    let passed: Bool
    let title: String
    let detail: String
}

struct TestError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Checks whether this app can build an instance inside Amethyst's folder.
///
/// Layout, taken from Amethyst's own Modrinth installer:
///   Documents/instances/<directory>/launcher_profiles.json
///   Documents/instances/<directory>/versions/<id>/<id>.json
///   Documents/instances/<directory>/custom_gamedir/<instance>/mods/*.jar
@MainActor
final class Tester: ObservableObject {
    static let gameVersion = "1.21.1"
    static let profileKey = "Folder Test"
    static let folderName = "multitools-folder-test"
    static let gameDir = "./custom_gamedir/\(folderName)"

    private enum Keys {
        static let bookmark = "amethystBookmark"
        static let previousProfile = "previousProfile"
        static let createdVersion = "createdVersion"
    }

    @Published var results: [StepResult] = []
    @Published var directories: [String] = []
    @Published var directory = ""
    @Published var isRunning = false
    @Published private(set) var root: URL?

    private let files = FileManager.default
    private let defaults = UserDefaults.standard

    init() { restoreBookmark() }

    // MARK: - Folder access

    func useFolder(_ url: URL) {
        results = []
        do {
            try withAccess(to: url) {
                try loadDirectories(in: url)
                let bookmark = try url.bookmarkData()
                defaults.set(bookmark, forKey: Keys.bookmark)
            }
            root = url
            pass("Folder opened", "Found \(directories.count) game folder(s) in Amethyst.")
        } catch {
            root = nil
            fail("Folder not usable", error)
        }
    }

    /// Reopens the folder picked last time, which the real app also needs.
    private func restoreBookmark() {
        guard let data = defaults.data(forKey: Keys.bookmark) else { return }
        do {
            var stale = false
            let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
            try withAccess(to: url) { try loadDirectories(in: url) }
            root = url
            pass("Folder remembered", "Reopened without asking you to pick it again.")
        } catch {
            fail("Folder not remembered", error)
        }
    }

    private func loadDirectories(in url: URL) throws {
        let instances = url.appendingPathComponent("instances", isDirectory: true)
        guard files.fileExists(atPath: instances.path) else {
            throw TestError("There is no \"instances\" folder here. Pick the main Amethyst folder, and open Amethyst once if it's new.")
        }
        let found = try files.contentsOfDirectory(at: instances, includingPropertiesForKeys: nil)
            .filter { files.fileExists(atPath: $0.appendingPathComponent("launcher_profiles.json").path) }
            .map(\.lastPathComponent)
            .sorted()
        guard !found.isEmpty else {
            throw TestError("Amethyst hasn't made its profile file yet. Open Amethyst once, close it, then try again.")
        }
        directories = found
        if !found.contains(directory) {
            directory = found.contains("default") ? "default" : found[0]
        }
    }

    private func withAccess<T>(to url: URL, _ work: () throws -> T) throws -> T {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        return try work()
    }

    // MARK: - Test

    func runTest() async {
        guard let root, !isRunning else { return }
        isRunning = true
        results = []
        let opened = root.startAccessingSecurityScopedResource()
        defer {
            if opened { root.stopAccessingSecurityScopedResource() }
            isRunning = false
        }

        let base = gameFolder(in: root)
        do {
            try checkWriting(in: base)
            pass("Can write files", "Made, read and deleted a small file.")

            let versionID = try await installFabric(in: base)
            pass("Fabric added", versionID)

            let mod = try await installFabricAPI(in: base)
            pass("Mod downloaded and verified", mod)

            try addProfile(versionID: versionID, in: base)
            pass("Instance added and selected", "\"\(Self.profileKey)\" is in Amethyst's profile file.")
        } catch {
            fail("Test stopped", error)
        }
    }

    private func gameFolder(in root: URL) -> URL {
        root.appendingPathComponent("instances", isDirectory: true)
            .appendingPathComponent(directory, isDirectory: true)
    }

    private func checkWriting(in base: URL) throws {
        let probe = base.appendingPathComponent("multitools-write-check.txt")
        let expected = Data("ok".utf8)
        try expected.write(to: probe)
        defer { try? files.removeItem(at: probe) }
        guard try Data(contentsOf: probe) == expected else {
            throw TestError("The file changed after it was written.")
        }
    }

    private func installFabric(in base: URL) async throws -> String {
        struct Entry: Decodable {
            struct Loader: Decodable {
                let version: String
                let stable: Bool
            }
            let loader: Loader
        }
        let list = "https://meta.fabricmc.net/v2/versions/loader/\(Self.gameVersion)"
        let entries = try JSONDecoder().decode([Entry].self, from: try await fetch(list))
        guard let loader = (entries.first { $0.loader.stable } ?? entries.first)?.loader.version else {
            throw TestError("Fabric has no loader for \(Self.gameVersion).")
        }

        let id = "fabric-loader-\(loader)-\(Self.gameVersion)"
        let folder = base.appendingPathComponent("versions/\(id)", isDirectory: true)
        let file = folder.appendingPathComponent("\(id).json")
        if files.fileExists(atPath: file.path) { return id }

        let json = try await fetch("\(list)/\(loader)/profile/json")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try json.write(to: file)
        defaults.set(id, forKey: Keys.createdVersion)
        return id
    }

    private func installFabricAPI(in base: URL) async throws -> String {
        struct Version: Decodable {
            struct File: Decodable {
                let url: String
                let filename: String
                let primary: Bool
                let hashes: [String: String]
            }
            let versionType: String
            let files: [File]
        }
        var link = URLComponents(string: "https://api.modrinth.com/v2/project/fabric-api/version")!
        link.queryItems = [
            URLQueryItem(name: "loaders", value: "[\"fabric\"]"),
            URLQueryItem(name: "game_versions", value: "[\"\(Self.gameVersion)\"]")
        ]
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let versions = try decoder.decode([Version].self, from: try await fetch(link.url!.absoluteString))
        let version = versions.first { $0.versionType == "release" } ?? versions.first
        guard let file = version?.files.first(where: { $0.primary }) ?? version?.files.first,
              let expected = file.hashes["sha512"] else {
            throw TestError("Modrinth has no Fabric API file for \(Self.gameVersion).")
        }
        // The name comes from the internet, so never let it point at another folder.
        let name = (file.filename as NSString).lastPathComponent
        guard name == file.filename, name.hasSuffix(".jar") else {
            throw TestError("Modrinth returned an unexpected file name.")
        }

        let data = try await fetch(file.url)
        let actual = SHA512.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actual == expected.lowercased() else {
            throw TestError("The download didn't match Modrinth's checksum.")
        }
        let mods = base.appendingPathComponent("custom_gamedir/\(Self.folderName)/mods", isDirectory: true)
        try files.createDirectory(at: mods, withIntermediateDirectories: true)
        try data.write(to: mods.appendingPathComponent(name))
        return name
    }

    // MARK: - Profile file

    private func readProfiles(in base: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: base.appendingPathComponent("launcher_profiles.json"))
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["profiles"] is [String: Any] else {
            throw TestError("Amethyst's profile file isn't in the expected format, so nothing was changed.")
        }
        return json
    }

    private func writeProfiles(_ json: [String: Any], in base: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: base.appendingPathComponent("launcher_profiles.json"))
    }

    private func isOurs(_ profile: Any?) -> Bool {
        (profile as? [String: Any])?["gameDir"] as? String == Self.gameDir
    }

    private func addProfile(versionID: String, in base: URL) throws {
        var json = try readProfiles(in: base)
        var profiles = json["profiles"] as? [String: Any] ?? [:]
        if let existing = profiles[Self.profileKey], !isOurs(existing) {
            throw TestError("You already have your own profile called \"\(Self.profileKey)\". Rename it first.")
        }

        let backup = base.appendingPathComponent("launcher_profiles.before-folder-test.json")
        if !files.fileExists(atPath: backup.path) {
            try files.copyItem(at: base.appendingPathComponent("launcher_profiles.json"), to: backup)
        }
        if let previous = json["selectedProfile"] as? String, previous != Self.profileKey {
            defaults.set(previous, forKey: Keys.previousProfile)
        }

        profiles[Self.profileKey] = [
            "name": Self.profileKey,
            "gameDir": Self.gameDir,
            "lastVersionId": versionID
        ]
        json["profiles"] = profiles
        json["selectedProfile"] = Self.profileKey
        try writeProfiles(json, in: base)

        let saved = try readProfiles(in: base)
        guard isOurs((saved["profiles"] as? [String: Any])?[Self.profileKey]) else {
            throw TestError("The profile didn't save.")
        }
    }

    // MARK: - Undo

    func undo() {
        guard let root, !isRunning else { return }
        results = []
        do {
            try withAccess(to: root) {
                let base = gameFolder(in: root)
                var json = try readProfiles(in: base)
                var profiles = json["profiles"] as? [String: Any] ?? [:]
                if isOurs(profiles[Self.profileKey]) {
                    profiles[Self.profileKey] = nil
                    json["profiles"] = profiles
                    if json["selectedProfile"] as? String == Self.profileKey {
                        let previous = defaults.string(forKey: Keys.previousProfile)
                        json["selectedProfile"] = previous.flatMap { profiles[$0] == nil ? nil : $0 }
                            ?? profiles.keys.sorted().first ?? "(Default)"
                    }
                    try writeProfiles(json, in: base)
                }
                try removeIfPresent(base.appendingPathComponent("custom_gamedir/\(Self.folderName)"))

                // Only remove Fabric if this test added it and nothing else uses it.
                if let id = defaults.string(forKey: Keys.createdVersion) {
                    let inUse = profiles.values.contains {
                        ($0 as? [String: Any])?["lastVersionId"] as? String == id
                    }
                    if !inUse { try removeIfPresent(base.appendingPathComponent("versions/\(id)")) }
                    defaults.removeObject(forKey: Keys.createdVersion)
                }
                try removeIfPresent(base.appendingPathComponent("launcher_profiles.before-folder-test.json"))
            }
            pass("Test removed", "Your other instances weren't touched.")
        } catch {
            fail("Couldn't finish removing the test", error)
        }
    }

    private func removeIfPresent(_ url: URL) throws {
        if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
    }

    // MARK: - Helpers

    private func fetch(_ address: String) async throws -> Data {
        guard let url = URL(string: address), url.scheme == "https" else {
            throw TestError("Bad download link.")
        }
        var request = URLRequest(url: url, timeoutInterval: 60)
        // Modrinth asks every app to identify itself.
        request.setValue("MultiTools-FolderTest/0.1 (themultitools.xyz)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw TestError("\(url.host ?? "The server") answered with error \(status).")
        }
        return data
    }

    private func pass(_ title: String, _ detail: String) {
        results.append(StepResult(passed: true, title: title, detail: detail))
    }

    private func fail(_ title: String, _ error: Error) {
        results.append(StepResult(passed: false, title: title, detail: error.localizedDescription))
    }
}
