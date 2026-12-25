import SwiftUI

enum AppTab: Hashable { case instances, discover, settings }

@MainActor
final class Router: ObservableObject {
    @Published var tab: AppTab = .instances
    @Published var showingCreate = false
}

@main
struct ModDockApp: App {
    @StateObject private var store = InstanceStore()
    @StateObject private var link = AmethystLink()
    @StateObject private var router = Router()

    init() {
        URLCache.shared = URLCache(memoryCapacity: 50 << 20, diskCapacity: 300 << 20)
        let bar = UITabBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = UIColor(Theme.background)
        UITabBar.appearance().standardAppearance = bar
        UITabBar.appearance().scrollEdgeAppearance = bar
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(link)
                .environmentObject(router)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: InstanceStore
    @EnvironmentObject private var router: Router
    #if DEBUG
    @State private var previewProject: Project?
    #endif

    var body: some View {
        TabView(selection: $router.tab) {
            InstancesView().tabItem { Label("Instances", systemImage: "square.stack.3d.up.fill") }.tag(AppTab.instances)
            DiscoverView().tabItem { Label("Discover", systemImage: "safari.fill") }.tag(AppTab.discover)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(AppTab.settings)
        }
        .sheet(isPresented: $router.showingCreate) { CreateInstanceView() }
        .alert("Something went wrong", isPresented: .init(get: { store.failure != nil }, set: { if !$0 { store.failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.failure ?? "") }
        .alert("These mods may clash", isPresented: .init(get: { store.conflict != nil }, set: { if !$0 { store.conflict = nil } }), presenting: store.conflict) { conflict in
            Button("Install anyway", role: .destructive) {
                Task { await store.install(conflict.projectID, title: conflict.title, version: conflict.version, into: conflict.instanceID, ignoringConflicts: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { conflict in
            Text("\(conflict.title) says it doesn't work with \(conflict.clashes.formatted(.list(type: .and))), which you have installed.")
        }
        .overlay(alignment: .top) {
            if let notice = store.notice {
                Text(notice).font(.subheadline).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.accentDim, in: RoundedRectangle(cornerRadius: Theme.radius))
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.accent))
                    .padding(.horizontal, 20).padding(.top, 8)
                    .onTapGesture { store.notice = nil }
                    .task(id: notice) {
                        UIAccessibility.post(notification: .announcement, argument: notice)
                        try? await Task.sleep(for: .seconds(5))
                        if store.notice == notice { store.notice = nil }
                    }
            }
        }
        #if DEBUG
        .task { await prepareScreenshots() }
        .fullScreenCover(item: $previewProject) { ProjectView(projectID: $0.id, title: $0.title) }
        #endif
    }

    #if DEBUG
    /// Used only by the automatic build to take screenshots.
    private func prepareScreenshots() async {
        let options = UserDefaults.standard
        switch options.string(forKey: "shotTab") {
        case "discover": router.tab = .discover
        case "settings": router.tab = .settings
        default: break
        }
        if options.bool(forKey: "shotSeed"), store.instances.isEmpty,
           let made = await store.create(name: "Survival World", gameVersion: "1.21.1", loader: .fabric) {
            await store.install("iris", title: "Iris Shaders", into: made.id)
            await store.install("dungeons-and-taverns", title: "Dungeons and Taverns", into: made.id)
        }
        if let id = options.string(forKey: "shotProject") { previewProject = try? await Modrinth.project(id) }
    }
    #endif
}
