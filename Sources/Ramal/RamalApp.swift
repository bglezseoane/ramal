import AppKit
import RamalCore
import SwiftUI

/// Receives the folders handed to the app: by the `ramal` command, or
/// dropped on its icon.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var open: ([URL]) -> Void = { _ in }

    func application(_ application: NSApplication, open urls: [URL]) {
        Self.open(urls.filter(\.isFileURL))
    }
}

@main
struct RamalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel

    init() {
        // Lets the plain executable (`swift run`) behave like a bundled app.
        NSApplication.shared.setActivationPolicy(.regular)
        let model = AppModel()
        _model = State(initialValue: model)
        AppDelegate.open = { urls in Task { await model.open(external: urls) } }
    }

    var body: some Scene {
        Window("Ramal", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 920, minHeight: 540)
                .onAppear {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    #if DEBUG
                    DebugSnapshot.schedule(model)
                    #endif
                }
        }
        .defaultSize(width: 1240, height: 780)
        .commands { AppCommands(model: model) }

        Settings {
            SettingsView(model: model)
        }
    }
}

struct AppCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button("Overview") { model.selection = .overview }
                .keyboardShortcut("0")
            Button("Go to Repository or Branch…") { model.paletteShown = true }
                .keyboardShortcut("k")
            Button("Reload Catalog") { model.reload() }
                .keyboardShortcut("r")
            Divider()
        }
        CommandMenu("Repository") {
            Button("Fetch") { model.repoModel?.fetch() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Pull") { model.repoModel?.pull() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Push") { model.repoModel?.push() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
            Divider()
            Button("New Branch…") {
                if let repo = model.repoModel { repo.prompt = .newBranch(from: repo.head?.name ?? "HEAD") }
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button("Open in \(model.config.openIn)") { model.repoModel?.openElsewhere() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Show in Finder") { model.repoModel?.revealInFinder() }
        }
    }
}

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 210, ideal: 260, max: 420)
        } detail: {
            detail
        }
        .overlay(alignment: .top) {
            if model.paletteShown {
                PaletteView(model: model)
            }
        }
        .sheet(item: $model.bulk) { run in
            BulkSheet(run: run) { model.bulk = nil }
        }
        .alert(
            "Cannot open it",
            isPresented: Binding(get: { model.openError != nil }, set: { if !$0 { model.openError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.openError ?? "")
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.selection {
        case .repo(let path):
            if let repoModel = model.repoModel, repoModel.repo.path == path {
                RepoView(model: repoModel, openIn: model.config.openIn)
                    .id(path)
            } else if let repo = model.repo(path) {
                RepoPlaceholder(model: model, repo: repo)
            } else {
                OverviewView(model: model)
            }
        case .overview, nil:
            OverviewView(model: model)
        }
    }
}

/// Shown for a catalog repo that cannot be opened: not cloned, being
/// cloned, still loading, or not a repository.
struct RepoPlaceholder: View {
    let model: AppModel
    let repo: CatalogRepo

    var body: some View {
        VStack(spacing: 18) {
            switch model.snapshots[repo.path] {
            case .missing:
                if model.cloning.contains(repo.path) {
                    ProgressView()
                    Text("Cloning \(repo.name)…").foregroundStyle(.secondary)
                    Button("Stop") { model.stopCloning(repo.path) }
                } else {
                    notCloned
                }
            case .broken(let message):
                ContentUnavailableView {
                    Label("Cannot open \(repo.name)", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message).textSelection(.enabled)
                } actions: {
                    if let url = model.url(for: repo) {
                        Button("Show in Finder") { model.reveal(url) }
                    }
                }
            case .ready, nil:
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(repo.name)
        .navigationSubtitle(repo.group)
    }

    private var notCloned: some View {
        ContentUnavailableView {
            Label("\(repo.name) is not cloned", systemImage: "icloud.and.arrow.down")
        } description: {
            VStack(spacing: 10) {
                Text(repo.url ?? "The manifest has no URL for this repository.")
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                    ForEach(repo.metadata.filter { !$0.value.isEmpty }, id: \.self) { field in
                        GridRow {
                            Text(field.key).foregroundStyle(.tertiary).gridColumnAlignment(.trailing)
                            Text(field.value)
                        }
                    }
                }
                .font(.caption)
                if let error = model.cloneErrors[repo.path] {
                    Text(error)
                        .font(.callout.monospaced())
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .frame(maxWidth: 520)
                }
            }
        } actions: {
            Button("Clone") { model.clone(repo) }
                .buttonStyle(.borderedProminent)
                .disabled(repo.url == nil)
        }
    }
}
