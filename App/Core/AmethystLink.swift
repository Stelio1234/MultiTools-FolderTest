import Foundation

/// Remembers the folder the player picked, so they only do it once.
@MainActor
final class AmethystLink: ObservableObject {
    @Published private(set) var folders: [String] = []
    @Published private(set) var problem: String?
    @Published var folder: String { didSet { defaults.set(folder, forKey: "amethystGameFolder") } }

    private var root: URL?
    private let defaults: UserDefaults
    var isLinked: Bool { root != nil }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        folder = defaults.string(forKey: "amethystGameFolder") ?? "default"
        guard let data = defaults.data(forKey: "amethystBookmark") else { return }
        var stale = false
        do {
            let url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
            try link(url)
        } catch {
            problem = "Amethyst's folder needs to be picked again."
        }
    }

    func link(_ url: URL) throws {
        do {
            let (names, bookmark) = try Self.access(url) {
                (try AmethystSync.gameFolders(in: url).map(\.lastPathComponent), try url.bookmarkData())
            }
            defaults.set(bookmark, forKey: "amethystBookmark")
            root = url
            folders = names
            problem = nil
            if !names.contains(folder) { folder = names.contains("default") ? "default" : names[0] }
        } catch {
            problem = error.localizedDescription
            throw error
        }
    }

    func unlink() {
        defaults.removeObject(forKey: "amethystBookmark")
        root = nil
        folders = []
    }

    /// Runs file work away from the main thread with access to the picked folder.
    func perform<T: Sendable>(_ work: @escaping @Sendable (AmethystSync) throws -> T) async throws -> T {
        guard let root else { throw AppError("Pick Amethyst's folder in Settings first.") }
        let name = folder
        return try await Task.detached {
            try Self.access(root) {
                let found = try AmethystSync.gameFolders(in: root)
                let base = found.first { $0.lastPathComponent == name } ?? found[0]
                return try work(AmethystSync(base: base))
            }
        }.value
    }

    nonisolated private static func access<T>(_ url: URL, _ work: () throws -> T) throws -> T {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        return try work()
    }
}

/// iOS refuses to hand over folders when an app was signed for a different bundle ID.
enum Signing {
    static let mismatch: String? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(
                from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil) as? [String: Any],
              let rights = plist["Entitlements"] as? [String: Any],
              let full = rights["application-identifier"] as? String,
              let bundle = Bundle.main.bundleIdentifier else { return nil }
        return mismatch(applicationIdentifier: full, bundleID: bundle)
    }()

    static func mismatch(applicationIdentifier: String, bundleID: String) -> String? {
        guard let dot = applicationIdentifier.firstIndex(of: ".") else { return nil }
        let signed = String(applicationIdentifier[applicationIdentifier.index(after: dot)...])
        if signed.hasSuffix("*") { return bundleID.hasPrefix(signed.dropLast()) ? nil : signed }
        return signed == bundleID ? nil : signed
    }
}
