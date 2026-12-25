import SwiftUI
import UniformTypeIdentifiers

@main
struct FolderTestApp: App {
    var body: some Scene {
        WindowGroup { ContentView().preferredColorScheme(.dark) }
    }
}

/// Colors from themultitools.xyz.
enum Theme {
    static let background = Color(red: 0x12 / 255, green: 0x12 / 255, blue: 0x12 / 255)
    static let surface = Color(red: 0x1e / 255, green: 0x1e / 255, blue: 0x1e / 255)
    static let button = Color(red: 0x2c / 255, green: 0x2c / 255, blue: 0x2c / 255)
    static let accent = Color(red: 0x4c / 255, green: 0xaf / 255, blue: 0x50 / 255)
    static let secondary = Color(red: 0xa6 / 255, green: 0xad / 255, blue: 0xb5 / 255)
    static let error = Color(red: 1, green: 0x4c / 255, blue: 0x4c / 255)
}

struct ContentView: View {
    @StateObject private var tester = Tester()
    @Environment(\.openURL) private var openURL
    @State private var isPicking = false
    @State private var openFailed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Folder Test").font(.largeTitle.bold())
                Text("Checks if a MultiTools app can add instances to Amethyst. Swipe Amethyst closed before you start.")
                    .foregroundStyle(Theme.secondary)

                action("1. Pick the Amethyst folder", primary: tester.root == nil) { isPicking = true }

                if tester.directories.count > 1 {
                    Picker("Game folder", selection: $tester.directory) {
                        ForEach(tester.directories, id: \.self) { Text($0) }
                    }
                    .tint(Theme.accent)
                }

                action(tester.isRunning ? "Working..." : "2. Add the test instance", primary: tester.root != nil) {
                    Task { await tester.runTest() }
                }
                .disabled(tester.root == nil || tester.isRunning)

                action("3. Open Amethyst", primary: false) {
                    openURL(URL(string: "amethyst://")!) { accepted in openFailed = !accepted }
                }

                action("Remove the test instance", primary: false) { tester.undo() }
                    .disabled(tester.root == nil || tester.isRunning)

                ForEach(tester.results) { result in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: result.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(result.passed ? Theme.accent : Theme.error)
                            .accessibilityLabel(result.passed ? "Passed" : "Failed")
                        VStack(alignment: .leading, spacing: 4) {
                            Text(result.title).font(.headline)
                            Text(result.detail).font(.subheadline).foregroundStyle(Theme.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .padding(20)
        }
        .background(Theme.background)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { tester.useFolder(url) }
        }
        .alert("Couldn't open Amethyst", isPresented: $openFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Open it from your Home Screen instead, and tell Claude the link didn't work.")
        }
    }

    private func action(_ title: String, primary: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 50)
        }
        .foregroundStyle(primary ? Theme.background : Color.white)
        .background(primary ? Theme.accent : Theme.button, in: RoundedRectangle(cornerRadius: 8))
    }
}
