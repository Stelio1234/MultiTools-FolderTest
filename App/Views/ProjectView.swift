import SwiftUI

struct ProjectView: View {
    let projectID: String
    let title: String
    @EnvironmentObject private var store: InstanceStore
    @EnvironmentObject private var router: Router
    @Environment(\.dismiss) private var dismiss
    @State private var project: Project?
    @State private var versions: [ProjectVersion] = []
    @State private var chosen: ProjectVersion?
    @State private var extras: [ModItem] = []
    @State private var fits: Bool?
    @State private var problem: String?
    @State private var shot = 0

    private var isPack: Bool { project?.projectType == "modpack" }
    private var installed: Bool { store.target?.mods.contains { $0.projectID == project?.id } ?? false }

    var body: some View {
        ScrollView {
            if let project { content(project) } else if let problem {
                VStack(spacing: 16) {
                    Text(problem).foregroundStyle(Theme.secondary)
                    Button("Try again") { Task { await load() } }.buttonStyle(SecondaryButton())
                }
                .padding(20).padding(.top, 140)
            } else { ProgressView().padding(.top, 240).frame(maxWidth: .infinity) }
        }
        .ignoresSafeArea(edges: .top)
        .background(Theme.background)
        .safeAreaInset(edge: .bottom) { if project != nil { footer } }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: Theme.radius))
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.borderStrong))
            }
            .buttonStyle(.plain).padding(.leading, 16).padding(.top, 4).accessibilityLabel("Back")
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
        .onChange(of: store.targetID) { Task { await loadVersions() } }
    }

    private func load() async {
        problem = nil
        do {
            project = try await Modrinth.project(projectID)
            await loadVersions()
        } catch { problem = error is URLError ? "Couldn't reach Modrinth. Check your connection." : error.localizedDescription }
    }

    private func loadVersions() async {
        guard let project else { return }
        extras = []
        fits = nil
        if isPack {
            versions = (try? await Modrinth.versions(project.id, loaders: ["fabric", "quilt"], gameVersion: nil)) ?? []
            chosen = versions.first { $0.versionType == "release" } ?? versions.first
            fits = chosen != nil
        } else if let target = store.target, target.loader != .vanilla {
            do {
                let items = try await InstallPlan.make(for: project.id, in: target).items()
                extras = items.filter { $0.projectID != project.id }
                fits = true
            } catch { fits = false }
        }
    }

    @ViewBuilder private func content(_ project: Project) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if project.pictures.isEmpty {
                ZStack { Theme.surface; ProjectIcon(url: project.iconUrl, size: 136).padding(.top, 40) }.frame(height: 290)
            } else {
                TabView(selection: $shot) {
                    ForEach(Array(project.pictures.enumerated()), id: \.offset) { RemoteImage(url: $1.best).tag($0) }
                }
                .tabViewStyle(.page(indexDisplayMode: .never)).frame(height: 290)
                if project.pictures.count > 1 { thumbnails(project) }
            }
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    ProjectIcon(url: project.iconUrl, size: 72)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(project.title).font(.title2.bold())
                        Text(project.description).font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                }
                HStack(spacing: 0) {
                    stat(project.downloads.short, "Downloads")
                    Divider().overlay(Theme.border)
                    stat(project.followers.short, "Followers")
                    Divider().overlay(Theme.border)
                    stat(project.updated.modrinthDate?.formatted(.dateTime.month(.abbreviated).day()) ?? "Unknown", "Updated")
                }
                .padding(.vertical, 16).card()
                if !extras.isEmpty { needs }
                Text(isPack ? "About this modpack" : "About this mod").font(.title3.bold())
                DescriptionView(markdown: project.body)
                FlowTags(tags: project.categories.map(\.tagTitle))
                VStack(spacing: 0) {
                    detail("Total downloads", project.downloads.formatted())
                    detail("First released", project.published.modrinthDate?.formatted(.dateTime.month(.wide).year()) ?? "Unknown")
                    detail("License", project.license.map { $0.name?.isEmpty == false ? $0.name! : $0.id } ?? "Unknown")
                }
                Link("View on Modrinth", destination: URL(string: "https://modrinth.com/project/\(project.id)")!).frame(minHeight: 44)
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
    }

    private func thumbnails(_ project: Project) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(project.pictures.enumerated()), id: \.offset) { index, picture in
                    Button { withAnimation { shot = index } } label: {
                        RemoteImage(url: picture.url).frame(width: 84, height: 52).clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(shot == index ? Theme.accent : Theme.border, lineWidth: 2))
                    }
                    .buttonStyle(.plain).accessibilityLabel(picture.title ?? "Screenshot \(index + 1)")
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var needs: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Also adds").font(.headline)
            ForEach(extras) { item in
                HStack(spacing: 12) { ProjectIcon(url: item.iconURL, size: 36); Text(item.title) }
            }
            Text("This mod needs \(extras.count == 1 ? "it" : "them"), so you get everything at once.").font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentDim, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.accent))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    private func detail(_ name: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.border)
            HStack(alignment: .top) { Text(name).foregroundStyle(Theme.secondary); Spacer(); Text(value).multilineTextAlignment(.trailing) }
                .font(.subheadline).padding(.vertical, 12)
        }
    }

    @ViewBuilder private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isPack { packFooter } else { modFooter }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(Theme.surface.ignoresSafeArea()).overlay(alignment: .top) { Divider().overlay(Theme.border) }
    }

    @ViewBuilder private var packFooter: some View {
        if let project, let chosen {
            Menu {
                ForEach(versions.prefix(30)) { item in Button("Minecraft \(item.gameVersions.last ?? ""), \(item.versionNumber)") { self.chosen = item } }
            } label: {
                HStack { Text("Minecraft \(chosen.gameVersions.last ?? "") (\(chosen.versionNumber))").lineLimit(1); Image(systemName: "chevron.down").font(.caption) }
                    .font(.subheadline).foregroundStyle(Theme.secondary).frame(minHeight: 36)
            }
            progressButton(job: project.id, title: "Create instance") { Task { await store.installPack(project, version: chosen) } }
        } else {
            Text(fits == nil ? "Checking versions..." : "This pack has no Fabric or Quilt version.").font(.subheadline).foregroundStyle(Theme.secondary)
        }
    }

    @ViewBuilder private var modFooter: some View {
        if let target = store.target, target.loader != .vanilla {
            Label {
                Text(fits == nil ? "Checking \(target.name)..." : fits! ? "Works with \(target.name)" : "Doesn't support \(target.name) (\(target.versionLabel))")
            } icon: {
                Image(systemName: fits == false ? "xmark" : "checkmark").foregroundStyle(fits == false ? Theme.error : Theme.accent)
            }
            .font(.subheadline).foregroundStyle(Theme.secondary)
            if installed {
                Button("Added to \(target.name)") {}.buttonStyle(SecondaryButton()).disabled(true)
            } else {
                progressButton(job: projectID, title: "Install") {
                    Task { await store.install(project?.id ?? projectID, title: project?.title ?? title, into: target.id) }
                }
                .disabled(fits == false)
            }
        } else {
            Text("Make a Fabric instance to add mods to.").font(.subheadline).foregroundStyle(Theme.secondary)
            Button("New instance") { router.showingCreate = true }.buttonStyle(PrimaryButton())
        }
    }

    private func progressButton(job: String, title: String, action: @escaping () -> Void) -> some View {
        Group {
            if let value = store.jobs[project?.id ?? job] {
                ZStack {
                    GeometryReader { box in Color(hex: 0x2f6b32).frame(width: box.size.width * value) }
                    Text(value > 0 ? "Installing \(Int(value * 100))%" : "Getting ready...").font(.headline).monospacedDigit()
                }
                .frame(height: 50).background(Theme.accentDim).clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.accent))
            } else { Button(title, action: action).buttonStyle(PrimaryButton()) }
        }
    }
}

struct FlowTags: View {
    let tags: [String]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tags, id: \.self) {
                    Text($0).font(.subheadline).foregroundStyle(Theme.secondary).padding(.horizontal, 10).padding(.vertical, 6)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.border))
                }
            }
            .padding(1)
        }
    }
}
