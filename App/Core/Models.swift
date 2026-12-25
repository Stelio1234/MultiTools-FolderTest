import Foundation

enum Loader: String, Codable, CaseIterable, Identifiable {
    case fabric, quilt, vanilla
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// Quilt can run most Fabric mods too.
    var modrinthLoaders: [String] {
        switch self {
        case .fabric: return ["fabric"]
        case .quilt: return ["quilt", "fabric"]
        case .vanilla: return []
        }
    }
}

enum ModSource: String, CaseIterable, Identifiable {
    case modrinth = "Modrinth"
    case curseForge = "CurseForge"
    var id: String { rawValue }
    var note: String {
        self == .modrinth ? "Open catalog with no sign-in." : "Coming once access is approved."
    }
}

/// A file from the internet, and where it goes inside an instance.
struct RemoteFile: Codable, Equatable {
    var path: String
    var url: String
    var sha1: String
    var sha512: String
    var size: Int
}

struct ModItem: Codable, Identifiable, Equatable {
    var projectID: String?
    var versionID: String?
    var title: String
    var versionNumber: String
    var iconURL: String?
    var file: RemoteFile
    var isEnabled = true
    /// Projects that asked for exactly this version, so it isn't updated on its own.
    var pinnedBy: [String] = []

    var id: String { projectID ?? file.path }
    var installedPath: String { isEnabled ? file.path : file.path + ".disabled" }
}

struct Instance: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var slug: String
    var gameVersion: String
    var loader: Loader
    var loaderVersion: String?
    /// The version name Amethyst launches, such as fabric-loader-0.16.9-1.21.1.
    var launchVersion: String
    var mods: [ModItem] = []
    var extraFiles: [RemoteFile] = []
    var artURL: String?
    var iconURL: String?
    var lastOpened: Date?
    /// Files this app has put in Amethyst, as path to SHA-1.
    var synced: [String: String] = [:]
    /// The mods from before the last update, for undo.
    var beforeUpdate: [ModItem]?

    var gameDir: String { "./custom_gamedir/\(slug)" }
    var versionLabel: String { "\(loader.title) \(gameVersion)" }
    var modCount: String {
        mods.isEmpty ? "no mods" : mods.count == 1 ? "1 mod" : "\(mods.count) mods"
    }

    static func makeSlug(_ name: String) -> String {
        let plain = name.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        let words = plain.unicodeScalars
            .map { ("a"..."z").contains($0) || ("0"..."9").contains($0) ? String($0) : "-" }
            .joined().split(separator: "-").joined(separator: "-")
        let base = words.isEmpty ? "instance" : String(words.prefix(32))
        return "\(base)-\(UUID().uuidString.prefix(4).lowercased())"
    }
}

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Paths come from downloaded packs, so they must stay inside the instance.
enum SafePath {
    static func check(_ path: String) throws -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let bad = path.isEmpty || path.hasPrefix("/") || path.contains("\\") || path.contains(":")
            || path.contains("\0") || parts.contains { $0.isEmpty || $0 == "." || $0 == ".." }
        if bad { throw AppError("This pack has an unsafe file path, so it was stopped.") }
        return path
    }
}
