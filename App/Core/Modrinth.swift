import Foundation

enum ProjectKind: String, CaseIterable, Identifiable {
    case mod, modpack
    var id: String { rawValue }
    var title: String { self == .mod ? "Mods" : "Modpacks" }
}

struct SearchHit: Decodable, Identifiable, Hashable {
    let projectId: String
    let projectType: String
    let title: String
    let author: String
    let description: String
    let downloads: Int
    let iconUrl: String?
    let gallery: [String]?
    let featuredGallery: String?
    var id: String { projectId }
    var art: String? { featuredGallery ?? gallery?.first }
}

struct SearchPage: Decodable {
    let hits: [SearchHit]
    let totalHits: Int
}

struct Project: Decodable, Identifiable {
    struct Picture: Decodable, Hashable {
        let url: String
        let rawUrl: String?
        let featured: Bool
        let title: String?
        var best: String { rawUrl ?? url }
    }
    struct License: Decodable { let id: String; let name: String? }
    let id: String
    let slug: String
    let projectType: String
    let title: String
    let description: String
    let body: String
    let downloads: Int
    let followers: Int
    let iconUrl: String?
    let gallery: [Picture]?
    let published: String
    let updated: String
    let license: License?
    let categories: [String]
    /// The creator's chosen cover comes first.
    var pictures: [Picture] {
        let all = gallery ?? []
        return all.filter(\.featured) + all.filter { !$0.featured }
    }
}

struct ProjectVersion: Decodable, Identifiable {
    struct File: Decodable {
        let url: String
        let filename: String
        let primary: Bool
        let size: Int
        let hashes: [String: String]
    }
    struct Dependency: Decodable {
        let versionId: String?
        let projectId: String?
        let dependencyType: String
    }
    let id: String
    let projectId: String
    let name: String
    let versionNumber: String
    let versionType: String
    let gameVersions: [String]
    let loaders: [String]
    let files: [File]
    let dependencies: [Dependency]

    var mainFile: File? { files.first(where: \.primary) ?? files.first }

    func remoteFile(in folder: String) throws -> RemoteFile {
        guard let file = mainFile, let sha1 = file.hashes["sha1"], let sha512 = file.hashes["sha512"] else {
            throw AppError("\(name) has no file to download.")
        }
        let path = try SafePath.check("\(folder)/\(file.filename)")
        guard path.split(separator: "/").count == 2 else { throw AppError("\(name) has an odd file name.") }
        return RemoteFile(path: path, url: file.url, sha1: sha1, sha512: sha512, size: file.size)
    }

    func supports(_ instance: Instance) -> Bool {
        gameVersions.contains(instance.gameVersion)
            && !Set(loaders).isDisjoint(with: instance.loader.modrinthLoaders)
    }
}

enum Modrinth {
    static let fabricAPI = "P7dR8mSH"

    static func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var parts = URLComponents(string: "https://api.modrinth.com/v2/\(path)")!
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            // "+" is legal in a query but servers read it as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return parts.url!
    }

    static func list(_ values: [String]) -> String {
        String(data: try! JSONEncoder().encode(values), encoding: .utf8)!
    }

    static func search(_ query: String, kind: ProjectKind, category: String?, gameVersion: String?,
                       loaders: [String], offset: Int) async throws -> SearchPage {
        var facets = [["project_type:\(kind.rawValue)"]]
        if let category { facets.append(["categories:\(category)"]) }
        if let gameVersion { facets.append(["versions:\(gameVersion)"]) }
        if !loaders.isEmpty { facets.append(loaders.map { "categories:\($0)" }) }
        let encoded = String(data: try JSONEncoder().encode(facets), encoding: .utf8)!
        return try await Network.json(SearchPage.self, url("search", [
            "query": query, "facets": encoded, "offset": "\(offset)", "limit": "20",
            "index": query.isEmpty ? "downloads" : "relevance"
        ]))
    }

    static func project(_ id: String) async throws -> Project {
        try await Network.json(Project.self, url("project/\(id)"))
    }

    static func projects(_ ids: [String]) async throws -> [Project] {
        var result: [Project] = []
        for start in stride(from: 0, to: ids.count, by: 100) {
            let part = Array(ids[start..<min(start + 100, ids.count)])
            result += try await Network.json([Project].self, url("projects", ["ids": list(part)]))
        }
        return result
    }

    static func versions(_ projectID: String, loaders: [String], gameVersion: String?) async throws -> [ProjectVersion] {
        var query = ["include_changelog": "false"]
        if !loaders.isEmpty { query["loaders"] = list(loaders) }
        if let gameVersion { query["game_versions"] = list([gameVersion]) }
        return try await Network.json([ProjectVersion].self, url("project/\(projectID)/version", query))
    }

    static func version(_ id: String) async throws -> ProjectVersion {
        try await Network.json(ProjectVersion.self, url("version/\(id)"))
    }

    /// The newest finished version, or the newest test version if that's all there is.
    static func bestVersion(_ projectID: String, for instance: Instance) async throws -> ProjectVersion? {
        let all = try await versions(projectID, loaders: instance.loader.modrinthLoaders, gameVersion: instance.gameVersion)
        return all.first { $0.versionType == "release" } ?? all.first
    }

    /// Newest matching version for each installed file, keyed by the file's SHA-1.
    static func updates(for mods: [ModItem], in instance: Instance) async throws -> [String: ProjectVersion] {
        struct Body: Encodable {
            let hashes: [String]
            let algorithm = "sha1"
            let loaders: [String]
            let game_versions: [String]
        }
        let body = Body(hashes: mods.map(\.file.sha1), loaders: instance.loader.modrinthLoaders,
                        game_versions: [instance.gameVersion])
        // Decoded without key conversion, since the keys here are hashes.
        return try await Network.json([String: ProjectVersion].self, url("version_files/update"),
                                      body: try JSONEncoder().encode(body))
    }

    static func releases() async throws -> [String] {
        struct Tag: Decodable { let version: String; let versionType: String }
        return try await Network.json([Tag].self, url("tag/game_version"))
            .filter { $0.versionType == "release" }.map(\.version)
    }
}

enum LoaderMeta {
    /// Picks the newest stable loader and returns the file Amethyst launches it with.
    static func fetch(_ loader: Loader, gameVersion: String, version wanted: String? = nil) async throws
        -> (version: String, id: String, json: Data) {
        struct Entry: Decodable {
            struct Info: Decodable { let version: String; let stable: Bool? }
            let loader: Info
        }
        let base = loader == .quilt ? "https://meta.quiltmc.org/v3" : "https://meta.fabricmc.net/v2"
        let game = gameVersion.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: ".-_"))) ?? gameVersion
        var picked = wanted
        if picked == nil {
            let entries = try await Network.json([Entry].self, URL(string: "\(base)/versions/loader/\(game)")!)
            picked = (entries.first { $0.loader.stable ?? !$0.loader.version.contains("-") } ?? entries.first)?.loader.version
        }
        guard let version = picked, let link = URL(string: "\(base)/versions/loader/\(game)/\(version)/profile/json") else {
            throw AppError("\(loader.title) doesn't support Minecraft \(gameVersion) yet.")
        }
        let json = try await Network.data(link)
        guard let object = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let id = object["id"] as? String, try SafePath.check(id) == id, !id.contains("/") else {
            throw AppError("\(loader.title) sent an unexpected file.")
        }
        return (version, id, json)
    }
}
