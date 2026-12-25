import SwiftUI

@MainActor
final class DiscoverModel: ObservableObject {
    struct Request: Equatable {
        var kind = ProjectKind.mod
        var category: String?
        var query = ""
        var gameVersion: String?
        var loader: Loader = .fabric
    }
    @Published private(set) var hits: [SearchHit] = []
    @Published private(set) var featured: [SearchHit] = []
    @Published private(set) var covers: [String: String] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var problem: String?
    private var total = 0
    private var current = Request()

    func load(_ request: Request) async {
        current = request
        isLoading = true
        problem = nil
        defer { if current == request { isLoading = false } }
        do {
            let page = try await fetch(request, offset: 0)
            guard current == request, !Task.isCancelled else { return }
            hits = page.hits
            total = page.totalHits
            if request.query.isEmpty && request.category == nil {
                featured = Array(page.hits.filter { $0.art != nil }.prefix(6))
                await loadCovers()
            }
        } catch {
            guard current == request, !Task.isCancelled, (error as? URLError)?.code != .cancelled else { return }
            hits = []
            problem = error is URLError ? "Couldn't reach Modrinth. Check your connection." : error.localizedDescription
        }
    }

    func loadMore(after hit: SearchHit) async {
        guard hit.id == hits.last?.id, hits.count < total, !isLoading else { return }
        let request = current
        isLoading = true
        defer { isLoading = false }
        guard let page = try? await fetch(request, offset: hits.count), current == request else { return }
        let known = Set(hits.map(\.id))
        hits += page.hits.filter { !known.contains($0.id) }
    }

    private func fetch(_ request: Request, offset: Int) async throws -> SearchPage {
        try await Modrinth.search(request.query, kind: request.kind, category: request.category,
                                  gameVersion: request.kind == .mod ? request.gameVersion : nil,
                                  loaders: request.kind == .mod ? request.loader.modrinthLoaders : ["fabric", "quilt"], offset: offset)
    }

    /// Search only has small previews, so the big banner gets the full pictures.
    private func loadCovers() async {
        let wanted = featured.map(\.id).filter { covers[$0] == nil }
        guard !wanted.isEmpty, let projects = try? await Modrinth.projects(wanted) else { return }
        for project in projects { covers[project.id] = project.pictures.first?.best }
    }
}

struct DiscoverView: View {
    @EnvironmentObject private var store: InstanceStore
    @EnvironmentObject private var router: Router
    @StateObject private var model = DiscoverModel()
    @AppStorage("modSource") private var source = ModSource.modrinth
    @State private var kind = ProjectKind.mod
    @State private var category: String?
    @State private var query = ""
    @State private var hero = 0
    @State private var choosingSource = false

    private let categories: [(title: String, id: String)] = [
        ("Performance", "optimization"), ("Visuals", "decoration"), ("Adventure", "adventure"), ("Utility", "utility"),
        ("New worlds", "worldgen"), ("Mobs", "mobs"), ("Magic", "magic"), ("Technology", "technology"), ("Storage", "storage"), ("Food", "food")
    ]

    private var target: Instance? { store.target?.loader == .vanilla ? nil : store.target }
    private var request: DiscoverModel.Request {
        .init(kind: kind, category: kind == .mod ? category : nil, query: query.trimmingCharacters(in: .whitespaces),
              gameVersion: target?.gameVersion, loader: target?.loader ?? .fabric)
    }
    private var showsHero: Bool { source == .modrinth && request.query.isEmpty && request.category == nil && !model.featured.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if showsHero { heroPager } else { Color.clear.frame(height: 44) }
                    VStack(alignment: .leading, spacing: 16) {
                        controls
                        if source == .curseForge { curseForgeNote } else { results }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 24)
            }
            .ignoresSafeArea(edges: .top)
            .scrollDismissesKeyboard(.immediately)
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: SearchHit.self) { ProjectView(projectID: $0.projectId, title: $0.title) }
            .task(id: request) {
                if !request.query.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
                if !Task.isCancelled { await model.load(request) }
            }
            .onChange(of: kind) { hero = 0; query = ""; category = nil }
            .sheet(isPresented: $choosingSource) { SourcePicker(source: $source) }
        }
    }

    private var heroPager: some View {
        let index = min(hero, model.featured.count - 1)
        let hit = model.featured[index]
        return ZStack(alignment: .bottomLeading) {
            ZStack {
                RemoteImage(url: model.covers[hit.id] ?? hit.art)
                CoverFade()
            }
            .id(hit.id).transition(.opacity)
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .bottom, spacing: 14) {
                    ProjectIcon(url: hit.iconUrl)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hit.title).font(.title.bold()).lineLimit(2).minimumScaleFactor(0.75)
                        Text("\(hit.downloads.short) downloads").font(.subheadline)
                    }
                }
                Text(hit.description).lineLimit(2).font(.callout)
                HStack(spacing: 10) {
                    NavigationLink(value: hit) { Text(kind == .mod ? "See the mod" : "See the modpack") }.buttonStyle(PrimaryButton())
                    Button { moveHero(by: 1) } label: { Image(systemName: "chevron.right").frame(width: 50) }
                        .buttonStyle(SecondaryButton()).frame(width: 50).accessibilityLabel("Next featured")
                }
            }
            .padding(.horizontal, 20)
        }
        .frame(height: 440)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { drag in
            let sideways = drag.translation.width
            if abs(sideways) > 50, abs(sideways) > abs(drag.translation.height) * 1.5 { moveHero(by: sideways < 0 ? 1 : -1) }
        })
    }

    private func moveHero(by step: Int) {
        let count = model.featured.count
        guard count > 0 else { return }
        withAnimation(.easeInOut(duration: 0.25)) { hero = (min(hero, count - 1) + step + count) % count }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    ForEach(ProjectKind.allCases) { item in
                        Button { kind = item } label: {
                            Text(item.title).font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(kind == item ? Theme.background : .white)
                                .background(kind == item ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(kind == item ? .isSelected : [])
                    }
                }
                .padding(3).background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border))
                Button { choosingSource = true } label: {
                    HStack(spacing: 6) { Text(source.rawValue); Image(systemName: "chevron.down").font(.caption) }
                        .font(.subheadline.weight(.semibold)).frame(width: 128, height: 50)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border))
                }
                .buttonStyle(.plain).accessibilityLabel("Mod source, \(source.rawValue)")
            }
            HStack {
                TextField("", text: $query, prompt: Text(kind == .mod ? "Search mods" : "Search modpacks").foregroundStyle(Theme.secondary))
                    .autocorrectionDisabled().submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary) }.accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 14).frame(height: 48).background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radius))
            if kind == .mod {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("All", nil)
                        ForEach(categories, id: \.id) { chip($0.title, $0.id) }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.horizontal, -20)
            }
        }
    }

    private func chip(_ title: String, _ id: String?) -> some View {
        Button { category = id } label: {
            Text(title).font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 44)
                .background(category == id ? Theme.accentDim : Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radius))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(category == id ? Theme.accent : Theme.border))
        }
        .buttonStyle(.plain).accessibilityAddTraits(category == id ? .isSelected : [])
    }

    private var heading: String {
        if !request.query.isEmpty { return "Results" }
        if let id = request.category { return categories.first { $0.id == id }?.title ?? "Mods" }
        return kind == .mod ? "Popular mods" : "Popular modpacks"
    }

    @ViewBuilder private var results: some View {
        HStack {
            Text(heading).font(.title3.bold())
            Spacer()
            if kind == .mod { targetMenu }
        }
        if let problem = model.problem {
            VStack(alignment: .leading, spacing: 12) {
                Text(problem).foregroundStyle(Theme.secondary)
                Button("Try again") { Task { await model.load(request) } }.buttonStyle(SecondaryButton())
            }
        } else if model.hits.isEmpty && !model.isLoading {
            Text("Nothing matches. Try another word.").foregroundStyle(Theme.secondary).padding(.vertical, 16)
        }
        LazyVStack(spacing: 12) {
            ForEach(model.hits) { hit in
                Group { if kind == .mod { ModRow(hit: hit) } else { PackCard(hit: hit) } }
                    .task { await model.loadMore(after: hit) }
            }
        }
        if model.isLoading { ProgressView().frame(maxWidth: .infinity).padding() }
    }

    private var targetMenu: some View {
        Menu {
            ForEach(store.instances.filter { $0.loader != .vanilla }) { item in
                Button { store.targetID = item.id } label: {
                    if item.id == target?.id { Label("\(item.name), \(item.versionLabel)", systemImage: "checkmark") }
                    else { Text("\(item.name), \(item.versionLabel)") }
                }
            }
            Button { router.showingCreate = true } label: { Label("New instance", systemImage: "plus") }
        } label: {
            HStack(spacing: 5) {
                Text(target.map { "For \($0.name)" } ?? "Pick an instance").lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.subheadline).foregroundStyle(Theme.secondary).frame(minHeight: 44)
        }
    }

    private var curseForgeNote: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("CurseForge is coming").font(.title3.bold())
            Text("Its mods and modpacks will show up here once access is approved.").foregroundStyle(Theme.secondary)
            Button("Browse Modrinth") { source = .modrinth }.buttonStyle(PrimaryButton())
        }
        .padding(20).card()
    }
}

struct ModRow: View {
    let hit: SearchHit
    @EnvironmentObject private var store: InstanceStore
    @EnvironmentObject private var router: Router
    var body: some View {
        HStack(spacing: 12) {
            NavigationLink(value: hit) {
                HStack(spacing: 14) {
                    ProjectIcon(url: hit.iconUrl)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hit.title).font(.headline).lineLimit(2)
                        Text(hit.description).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(2)
                        Label(hit.downloads.short, systemImage: "arrow.down.to.line").font(.subheadline)
                            .accessibilityLabel("\(hit.downloads.short) downloads")
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            InstallButton(done: store.target?.mods.contains { $0.projectID == hit.projectId } ?? false,
                          progress: store.jobs[hit.projectId], title: hit.title) {
                guard let target = store.target else { router.showingCreate = true; return }
                Task { await store.install(hit.projectId, title: hit.title, into: target.id) }
            }
        }
        .padding(12).card()
    }
}

struct PackCard: View {
    let hit: SearchHit
    var body: some View {
        NavigationLink(value: hit) {
            VStack(spacing: 0) {
                RemoteImage(url: hit.art ?? hit.iconUrl).frame(height: 140)
                HStack(spacing: 12) {
                    ProjectIcon(url: hit.iconUrl, size: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hit.title).font(.headline).lineLimit(2)
                        Text("\(hit.downloads.short) downloads").font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                }
                .padding(14)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius)).card()
        }
        .buttonStyle(.plain)
    }
}

struct SourcePicker: View {
    @Binding var source: ModSource
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Where should mods come from?").font(.title2.bold())
            Text("You can switch any time.").foregroundStyle(Theme.secondary)
            ForEach(ModSource.allCases) { item in
                Button { source = item; dismiss() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.rawValue).font(.headline)
                        Text(item.note).font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    .background(source == item ? Theme.accentDim : Theme.raised, in: RoundedRectangle(cornerRadius: Theme.radius))
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(source == item ? Theme.accent : Theme.border))
                }
                .buttonStyle(.plain).accessibilityAddTraits(source == item ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(20).padding(.top, 12)
        .presentationDetents([.height(320)]).presentationBackground(Theme.surface)
    }
}
