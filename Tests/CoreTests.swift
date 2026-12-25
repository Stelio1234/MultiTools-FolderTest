import XCTest
@testable import ModDock

final class SyncTests: XCTestCase {
    private let files = FileManager.default
    private var root: URL!
    private var base: URL { root.appendingPathComponent("instances/default") }
    private var library: URL { root.appendingPathComponent("library") }

    override func setUpWithError() throws {
        root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: base, withIntermediateDirectories: true)
        try write("{\"profiles\":{\"Mine\":{\"name\":\"Mine\",\"lastVersionId\":\"1.20.1\"}},\"selectedProfile\":\"Mine\",\"other\":1}", base.appendingPathComponent("launcher_profiles.json"))
        try write("{\"id\":\"fabric-loader-1-1.21.1\"}", library.appendingPathComponent("version.json"))
        try write("a", library.appendingPathComponent("files/mods/a.jar"))
        try write("b", library.appendingPathComponent("files/mods/b.jar"))
        try write("pack", library.appendingPathComponent("overrides/config/x.txt"))
    }
    override func tearDown() { try? files.removeItem(at: root) }

    private func write(_ text: String, _ url: URL) throws {
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func text(_ path: String) -> String? { try? String(contentsOf: base.appendingPathComponent(path), encoding: .utf8) }
    private func profiles() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: base.appendingPathComponent("launcher_profiles.json"))) as! [String: Any]
    }
    private func mod(_ name: String) -> ModItem {
        ModItem(projectID: name, title: name, versionNumber: "1", file: .init(path: "mods/\(name).jar", url: "", sha1: name, sha512: "", size: 1))
    }
    private func sample() -> Instance {
        Instance(name: "World", slug: "world-1", gameVersion: "1.21.1", loader: .fabric, loaderVersion: "1", launchVersion: "fabric-loader-1-1.21.1", mods: [mod("a"), mod("b")])
    }

    func testWriteChangeAndRemove() throws {
        let picked = try XCTUnwrap(AmethystSync.gameFolders(in: root).first)
        XCTAssertEqual(try AmethystSync.gameFolders(in: root.appendingPathComponent("instances")).count, 1)
        XCTAssertEqual(try AmethystSync.gameFolders(in: base).count, 1)
        XCTAssertThrowsError(try AmethystSync.gameFolders(in: library))
        let sync = AmethystSync(base: picked)
        var item = sample()
        item.synced = try sync.write(item, library: library)
        let game = "custom_gamedir/world-1"
        XCTAssertEqual(text("\(game)/mods/a.jar"), "a")
        XCTAssertEqual(text("\(game)/config/x.txt"), "pack")
        XCTAssertNotNil(text("versions/fabric-loader-1-1.21.1/fabric-loader-1-1.21.1.json"))
        XCTAssertNotNil(text(AmethystSync.backupFile))
        var json = try profiles()
        XCTAssertEqual(json["selectedProfile"] as? String, "World")
        XCTAssertEqual(json["other"] as? Int, 1)
        XCTAssertNotNil((json["profiles"] as! [String: Any])["Mine"])

        // Things the player did in the game must survive the next sync.
        try write("mine", base.appendingPathComponent("\(game)/config/x.txt"))
        try write("jar", base.appendingPathComponent("\(game)/mods/own.jar"))
        try write("save", base.appendingPathComponent("\(game)/saves/one/level.dat"))
        var list = json["profiles"] as! [String: [String: Any]]
        list["World"]!["renderer"] = "zink"
        json["profiles"] = list
        try JSONSerialization.data(withJSONObject: json).write(to: base.appendingPathComponent("launcher_profiles.json"))

        item.name = "Renamed"
        item.mods[0].isEnabled = false
        item.mods.removeLast()
        item.synced = try sync.write(item, library: library)
        XCTAssertNil(text("\(game)/mods/a.jar"))
        XCTAssertEqual(text("\(game)/mods/a.jar.disabled"), "a")
        XCTAssertNil(text("\(game)/mods/b.jar"))
        XCTAssertEqual(text("\(game)/mods/own.jar"), "jar")
        XCTAssertEqual(text("\(game)/config/x.txt"), "mine")
        XCTAssertEqual(text("\(game)/saves/one/level.dat"), "save")
        list = try profiles()["profiles"] as! [String: [String: Any]]
        XCTAssertNil(list["World"])
        XCTAssertEqual(list["Renamed"]?["renderer"] as? String, "zink")

        try sync.remove(item, deleteFiles: true)
        XCTAssertNil(text("\(game)/saves/one/level.dat"))
        json = try profiles()
        XCTAssertEqual(json["selectedProfile"] as? String, "Mine")
        XCTAssertEqual((json["profiles"] as! [String: Any]).count, 1)
    }

    func testNeverReplacesAnotherProfile() throws {
        var item = sample()
        item.name = "Mine"
        _ = try AmethystSync(base: base).write(item, library: library)
        let list = try profiles()["profiles"] as! [String: [String: Any]]
        XCTAssertEqual(list["Mine"]?["lastVersionId"] as? String, "1.20.1")
        XCTAssertNotNil(list["Mine 2"])
    }

    func testDamagedProfileFileIsLeftAlone() throws {
        try write("oops", base.appendingPathComponent("launcher_profiles.json"))
        XCTAssertThrowsError(try AmethystSync(base: base).write(sample(), library: library))
        XCTAssertEqual(text("launcher_profiles.json"), "oops")
        XCTAssertNil(text("custom_gamedir/world-1/mods/a.jar"))
    }

    func testUnsafePaths() {
        for bad in ["../x", "/x", "a/../b", "a//b", "", "C:x", "a\\b", "./a"] { XCTAssertThrowsError(try SafePath.check(bad), bad) }
        XCTAssertNoThrow(try SafePath.check("config/some mod/a+b.json"))
    }

    func testSigningMismatch() {
        XCTAssertNil(Signing.mismatch(applicationIdentifier: "TEAM.xyz.a", bundleID: "xyz.a"))
        XCTAssertNil(Signing.mismatch(applicationIdentifier: "TEAM.*", bundleID: "xyz.a"))
        XCTAssertNil(Signing.mismatch(applicationIdentifier: "TEAM.xyz.*", bundleID: "xyz.a"))
        XCTAssertEqual(Signing.mismatch(applicationIdentifier: "TEAM.com.other", bundleID: "xyz.a"), "com.other")
    }
}

/// These use the real Modrinth and Fabric services.
@MainActor
final class LiveTests: XCTestCase {
    private func makeStore() -> InstanceStore {
        InstanceStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    func testIrisBringsSodium() async throws {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let created = await store.create(name: "Test", gameVersion: "1.21.1", loader: .fabric)
        let made = try XCTUnwrap(created, store.failure ?? "")
        XCTAssertTrue(made.launchVersion.hasPrefix("fabric-loader-"))
        await store.install("YL57xq9U", title: "Iris", into: made.id)
        XCTAssertNil(store.failure)
        let after = try XCTUnwrap(store.instance(made.id))
        XCTAssertTrue(after.mods.contains { $0.projectID == "AANobbMI" }, "Sodium wasn't added")
        for item in after.mods {
            let file = store.library(after).appendingPathComponent("files/\(item.file.path)")
            XCTAssertEqual(try Network.sha512(of: file), item.file.sha512)
        }
        await store.checkForUpdates(made.id)
        XCTAssertNil(store.failure)

        // Sharing an instance and opening it again should give the same mods.
        let shared = try PackFile.export(after, library: store.library(after))
        await store.importPackFile(shared)
        XCTAssertNil(store.failure)
        XCTAssertEqual(Set(store.instances[0].mods.compactMap(\.projectID)), Set(after.mods.compactMap(\.projectID)))
        XCTAssertEqual(InstanceStore(root: store.root).instances.count, 2)
    }

    func testRealModpack() async throws {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let project = try await Modrinth.project("fabulously-optimized")
        let found = try await Modrinth.versions(project.id, loaders: ["fabric"], gameVersion: "1.21.1")
        await store.installPack(project, version: try XCTUnwrap(found.first))
        XCTAssertNil(store.failure)
        let pack = try XCTUnwrap(store.instances.first)
        XCTAssertGreaterThan(pack.mods.count, 10)
        XCTAssertEqual(pack.gameVersion, "1.21.1")
    }

    func testSearchAndQuilt() async throws {
        let page = try await Modrinth.search("shader c++", kind: .mod, category: "decoration", gameVersion: "1.21.1", loaders: ["fabric"], offset: 0)
        XCTAssertGreaterThanOrEqual(page.totalHits, 0)
        let popular = try await Modrinth.search("", kind: .modpack, category: nil, gameVersion: nil, loaders: ["fabric", "quilt"], offset: 20)
        XCTAssertEqual(popular.hits.count, 20)
        let quilt = try await LoaderMeta.fetch(.quilt, gameVersion: "1.21.1")
        XCTAssertTrue(quilt.id.contains("quilt"))
        let releases = try await Modrinth.releases()
        XCTAssertTrue(releases.contains("1.21.1"))
    }
}
