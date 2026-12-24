import AppKit
import Observation
import RamalCore

enum SidebarItem: Hashable {
    case overview
    case repo(String)
}

/// What is known about a catalog repo on disk.
enum RepoSnapshot: Equatable {
    case missing
    case broken(String)
    case ready(RepoStatus, [Branch])
}

/// A local branch that needs attention, for the overview.
struct AttentionItem: Identifiable {
    let repo: CatalogRepo
    let branch: Branch
    let status: RepoStatus
    let states: [AttentionState]

    var id: String { repo.path + "\u{0}" + branch.ref }
    var repoPath: String { repo.path }
    var branchName: String { branch.name }
    var date: Date { branch.date }
    /// Most pressing state first when sorting.
    var rank: Int { states.map(\.kind.rawValue).min() ?? Int.max }
    var kinds: Set<AttentionState.Kind> { Set(states.map(\.kind)) }
}

@MainActor
@Observable
final class AppModel {
    private(set) var config = Config.load()
    /// Every repository shown: the catalog's, then the ones opened by folder.
    private(set) var repos: [CatalogRepo] = []
    /// Repositories outside the catalog, opened from a shell or by dropping
    /// their folder on the app. Their path is absolute.
    private(set) var opened: [CatalogRepo] = []
    /// Why the last folder handed to the app could not be opened.
    var openError: String?
    private(set) var tree: [CatalogNode] = []
    private(set) var header: [String] = []
    private(set) var manifestError: String?
    private(set) var snapshots: [String: RepoSnapshot] = [:]
    private(set) var scanning = false
    private(set) var cloning: Set<String> = []
    private(set) var cloneErrors: [String: String] = [:]
    private(set) var repoModel: RepoModel?

    var selection: SidebarItem? = .overview {
        didSet { if selection != oldValue { openSelection() } }
    }
    var paletteShown = false
    var bulk: BulkRun?

    /// The rows of the manifest, or the repos found in the root folder.
    @ObservationIgnored private var catalog: [CatalogRepo] = []
    @ObservationIgnored private var manifestText = ""
    @ObservationIgnored private var manifestWatcher: Watcher?
    @ObservationIgnored private var lastScan = Date.distantPast
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Bumped whenever the list of repos or their location changes, so a scan
    /// started before cannot write its results over the new catalog.
    @ObservationIgnored private var catalogGeneration = 0
    @ObservationIgnored private var rescanRequested = false
    /// Repo models left while an operation ran, kept so its outcome (and git's
    /// refusal, if any) is still there on coming back.
    @ObservationIgnored private var parked: [String: RepoModel] = [:]
    @ObservationIgnored private var cloneTasks: [String: Task<Void, Never>] = [:]
    /// Keeps a scan that read a repo early from overwriting a later refresh of it.
    @ObservationIgnored private var freshness = Freshness<String>()

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.activated() }
        })
        opened = (UserDefaults.standard.stringArray(forKey: Pref.openedRepos) ?? [])
            .filter { $0.hasPrefix("/") }
            .map { CatalogRepo(path: $0, url: nil) }
        reload()
    }

    // MARK: Catalog

    func repo(_ path: String) -> CatalogRepo? {
        repos.first { $0.path == path }
    }

    func url(for repo: CatalogRepo) -> URL? {
        repo.location(root: config.rootURL)
    }

    func isCloned(_ path: String) -> Bool {
        switch snapshots[path] {
        case .missing: return false
        default: return true
        }
    }

    /// Reads the catalog again and rescans the repos: the manifest's rows, or
    /// without a manifest, the repos found in the root folder.
    func reload() {
        manifestWatcher = nil
        guard let url = config.manifestURL else {
            (header, snapshots, manifestError, manifestText) = ([], [:], nil, "")
            setCatalog([])
            let root = config.rootURL
            Task {
                if let root { await discover(in: root) }
                await scan()
            }
            return
        }
        loadManifest(from: url)
        // Watch the real folder: editors and scripts usually replace the file.
        let folder = url.resolvingSymlinksInPath().deletingLastPathComponent().path
        manifestWatcher = Watcher(path: folder) { [weak self] in
            MainActor.assumeIsolated { self?.manifestFolderChanged() }
        }
        Task { await scan() }
    }

    private func loadManifest(from url: URL) {
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            manifestText = text
            catalogGeneration += 1
            header = Manifest.header(text, delimiter: config.format.delimiter)
            setCatalog(try Manifest.parse(text, format: config.format))
            manifestError = nil
        } catch {
            setCatalog([])
            manifestError = error.localizedDescription
        }
        dropMissingSelection()
    }

    /// Looks for repos under `root` again. Returns whether the list changed.
    /// The folder is not watched: every git command would set it off.
    @discardableResult
    private func discover(in root: URL) async -> Bool {
        let found = await Task.detached { Discovery.repos(under: root) }.value
        // Settings may have changed while searching.
        guard config.manifestURL == nil, config.rootURL == root, found != catalog else { return false }
        catalogGeneration += 1
        setCatalog(found)
        dropMissingSelection()
        return true
    }

    /// Replaces the catalog's repos. An opened repo the catalog now lists
    /// is dropped, and the selection follows it to its catalog entry.
    private func setCatalog(_ rows: [CatalogRepo]) {
        catalog = rows
        tree = CatalogTree.build(rows)
        var moved: [String: String] = [:]
        if !opened.isEmpty {
            let listed = Dictionary(
                rows.compactMap { row in url(for: row).map { ($0.resolvingSymlinksInPath().path, row.path) } },
                uniquingKeysWith: { first, _ in first })
            for repo in opened {
                moved[repo.path] = listed[URL(fileURLWithPath: repo.path).resolvingSymlinksInPath().path]
            }
        }
        if !moved.isEmpty {
            opened.removeAll { moved[$0.path] != nil }
            saveOpened()
        }
        repos = rows + opened
        if case .repo(let path) = selection, let twin = moved[path] { selection = .repo(twin) }
    }

    private func saveOpened() {
        UserDefaults.standard.set(opened.map(\.path), forKey: Pref.openedRepos)
    }

    private func dropMissingSelection() {
        if case .repo(let path) = selection, repo(path) == nil {
            selection = .overview
        }
    }

    private func manifestFolderChanged() {
        guard let url = config.manifestURL,
              let text = try? String(contentsOf: url, encoding: .utf8), text != manifestText
        else { return }
        loadManifest(from: url)
        Task { await scan() }
    }

    private func settingsChanged() {
        let fresh = Config.load()
        guard fresh != config else { return }
        let reloading = fresh.catalogDiffers(from: config)
        config = fresh
        // Typing a post-clone command or an app name must not reset the views.
        guard reloading else { return }
        catalogGeneration += 1
        snapshots = [:]
        repoModel = nil
        parked = [:]
        reload()
        openSelection()
    }

    private func activated() {
        if let repoModel { Task { await repoModel.refresh() } }
        let stale = Date().timeIntervalSince(lastScan) > 120
        if config.manifestURL == nil, let root = config.rootURL {
            Task { if await discover(in: root) || stale { await scan() } }
        } else if stale {
            Task { await scan() }
        }
    }

    // MARK: Scanning

    /// Reads status and branches of every repo on disk, a few at a time.
    /// A scan asked for while one runs is not dropped: the running one starts
    /// over once it ends, and stops early if the catalog changed under it.
    func scan() async {
        if scanning {
            rescanRequested = true
            return
        }
        scanning = true
        defer {
            scanning = false
            lastScan = Date()
        }
        repeat {
            rescanRequested = false
            await scanOnce(generation: catalogGeneration)
        } while rescanRequested
    }

    private func scanOnce(generation: Int) async {
        let known = Set(repos.map(\.path))
        snapshots = snapshots.filter { known.contains($0.key) }

        // Tickets taken up front, before any read starts: never later than the read.
        var pending = repos.compactMap { repo in url(for: repo).map { (repo.path, $0, beginRead()) } }[...]
        var batch: [String: (ticket: Int, snapshot: RepoSnapshot)] = [:]
        await withTaskGroup(of: (String, Int, RepoSnapshot).self) { group in
            func addNext() {
                guard let (path, url, ticket) = pending.popFirst() else { return }
                group.addTask { (path, ticket, await AppModel.snapshot(at: url)) }
            }
            for _ in 0..<6 { addNext() }
            for await (path, ticket, snapshot) in group {
                guard generation == catalogGeneration else {
                    rescanRequested = true
                    group.cancelAll()
                    return
                }
                batch[path] = (ticket, snapshot)
                if batch.count >= 24 { flush(&batch) }
                addNext()
            }
        }
        if generation == catalogGeneration { flush(&batch) }
    }

    private func flush(_ batch: inout [String: (ticket: Int, snapshot: RepoSnapshot)]) {
        for (path, read) in batch where freshness.accept(path, readAt: read.ticket) && snapshots[path] != read.snapshot {
            snapshots[path] = read.snapshot
        }
        batch = [:]
        openSelection()
    }

    /// A ticket to take before reading a repo, for `update(_:_:readAt:)`.
    func beginRead() -> Int {
        freshness.begin()
    }

    func refresh(_ path: String) async {
        guard let repo = repo(path), let url = url(for: repo) else { return }
        let ticket = beginRead()
        update(path, await AppModel.snapshot(at: url), readAt: ticket)
    }

    /// Stores what a read that began at `ticket` found, unless a read that
    /// began later already stored its own.
    func update(_ path: String, _ snapshot: RepoSnapshot, readAt ticket: Int) {
        guard freshness.accept(path, readAt: ticket) else { return }
        if snapshots[path] != snapshot { snapshots[path] = snapshot }
        openSelection()
    }

    nonisolated private static func snapshot(at url: URL) async -> RepoSnapshot {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard Repository.exists(at: url) else { return .broken("This folder is not a Git repository.") }
        let repository = Repository(url: url)
        do {
            async let status = repository.status()
            async let branches = repository.branches()
            return .ready(try await status, try await branches)
        } catch {
            return .broken(error.localizedDescription)
        }
    }

    // MARK: Selection

    /// Keeps `repoModel` in step with the selected repo once it is readable.
    private func openSelection() {
        guard case .repo(let path) = selection, let repo = repo(path), let url = url(for: repo),
              case .ready(let status, let branches) = snapshots[path]
        else {
            park(repoModel)
            repoModel = nil
            return
        }
        guard repoModel?.repo.path != path else { return }
        park(repoModel)
        if let model = parked.removeValue(forKey: path) {
            repoModel = model
            Task { await model.refresh() }
        } else {
            let model = RepoModel(repo: repo, url: url, status: status, branches: branches, app: self)
            repoModel = model
            Task { await model.load() }
        }
        if let cloneError = cloneErrors.removeValue(forKey: path) { repoModel?.error = cloneError }
    }

    private func park(_ model: RepoModel?) {
        guard let model else { return }
        // A commit message being written must be there on the way back.
        if model.busy != nil || model.error != nil || !model.draft.isEmpty || model.amend {
            parked[model.repo.path] = model
        } else {
            parked[model.repo.path] = nil
        }
    }

    // MARK: Overview

    var attentionItems: [AttentionItem] {
        repos.flatMap { repo -> [AttentionItem] in
            guard case .ready(let status, let branches) = snapshots[repo.path] else { return [] }
            return branches.compactMap { branch in
                let states = Attention.states(for: branch, status: status)
                return states.isEmpty ? nil : AttentionItem(repo: repo, branch: branch, status: status, states: states)
            }
        }
    }

    /// States of a repo's checked-out branch, for the sidebar.
    func headStates(_ path: String) -> [AttentionState] {
        guard case .ready(let status, let branches) = snapshots[path],
              let head = branches.first(where: \.isHead)
        else { return [] }
        return Attention.states(for: head, status: status)
    }

    // MARK: Cloning

    func clone(_ repo: CatalogRepo) {
        guard let remote = repo.url, let destination = url(for: repo), !cloning.contains(repo.path) else { return }
        cloning.insert(repo.path)
        cloneErrors[repo.path] = nil
        let command = config.postClone.trimmingCharacters(in: .whitespaces)
        let values = repo.values(
            pathColumn: config.pathColumn.isEmpty ? (header.first ?? "path") : config.pathColumn,
            urlColumn: config.urlColumn.isEmpty ? (header.dropFirst().first ?? "url") : config.urlColumn)
        cloneTasks[repo.path] = Task {
            defer { cloneTasks[repo.path] = nil }
            do {
                try await Repository.clone(url: remote, to: destination)
            } catch is CancellationError {
                // git removes a half-made clone on SIGTERM; after a SIGKILL a folder may remain.
                cloneErrors[repo.path] = "Cloning was stopped."
            } catch {
                cloneErrors[repo.path] = error.localizedDescription
            }
            if cloneErrors[repo.path] == nil, !command.isEmpty {
                do {
                    try await Shell.run(Template.render(command, values: values), in: destination)
                } catch {
                    // Shown in the repo view once the clone opens.
                    cloneErrors[repo.path] = "Cloned, but the command run after cloning failed:\n" + error.localizedDescription
                }
            }
            cloning.remove(repo.path)
            await refresh(repo.path)
        }
    }

    func stopCloning(_ path: String) {
        cloneTasks[path]?.cancel()
    }

    // MARK: Bulk operations

    /// Fetches the repos of `items`, or every readable repo when `items` is nil.
    func planFetch(_ items: [AttentionItem]?) {
        let paths = items.map { Set($0.map(\.repoPath)) }
        let steps = repos.compactMap { repo -> BulkRun.Step? in
            guard paths?.contains(repo.path) ?? true, case .ready = snapshots[repo.path], let url = url(for: repo) else { return nil }
            return BulkRun.Step(repoPath: repo.path, url: url, summary: "Fetch all remotes and prune", operations: [.fetch])
        }
        present(BulkRun(
            title: "Fetch \(steps.count) \(steps.count == 1 ? "repository" : "repositories")",
            explanation: "Downloads new commits from every remote and forgets remote branches that were deleted. No local branch is changed.",
            action: "Fetch", steps: steps))
    }

    /// Fast-forwards the branches of `items` that are only behind their upstream.
    func planPull(_ items: [AttentionItem]) {
        let eligible = items.filter { item in
            guard item.states.contains(where: { $0.kind == .behind }) else { return false }
            return !item.branch.isHead || item.status.changes == 0
        }
        let steps = Dictionary(grouping: eligible, by: \.repoPath).sorted { $0.key < $1.key }.compactMap { path, items -> BulkRun.Step? in
            guard let repo = repo(path), let url = url(for: repo) else { return nil }
            let operations: [GitOperation] = items.compactMap { item in
                guard let upstreamRef = item.branch.upstreamRef else { return nil }
                return item.branch.isHead
                    ? .fastForwardHead(upstream: upstreamRef)
                    : .fastForward(local: item.branch.name, upstreamRef: upstreamRef)
            }
            return BulkRun.Step(
                repoPath: path, url: url,
                summary: "Fetch, then fast-forward " + items.map(\.branchName).joined(separator: ", "),
                operations: [.fetch] + operations)
        }
        present(BulkRun(
            title: "Pull \(eligible.count) \(eligible.count == 1 ? "branch" : "branches")",
            explanation: "Fetches each repository and moves these branches up to their upstream. Only fast-forwards: branches that have diverged are not included. Checked-out branches with uncommitted changes are skipped.",
            action: "Pull", steps: steps))
    }

    /// Deletes the branches of `items` whose upstream is gone, if fully merged.
    func planCleanUp(_ items: [AttentionItem]) {
        let gone = items.filter { $0.branch.upstreamGone && !$0.branch.isHead }
        // One step per repo: two git processes deleting refs in the same repo
        // would fight over its lock files.
        let steps = Dictionary(grouping: gone, by: \.repoPath).sorted { $0.key < $1.key }.compactMap { path, items -> BulkRun.Step? in
            guard let repo = repo(path), let url = url(for: repo) else { return nil }
            return BulkRun.Step(
                repoPath: path, url: url, summary: "Delete " + items.map(\.branchName).joined(separator: ", "),
                operations: items.map { .delete($0.branchName, force: false) })
        }
        present(BulkRun(
            title: "Delete \(gone.count) \(gone.count == 1 ? "branch" : "branches") whose upstream is gone",
            explanation: "Deletes these local branches. Git refuses any that is not fully merged, so no commit is lost; refusals are reported.",
            action: "Delete", steps: steps))
    }

    private func present(_ run: BulkRun) {
        run.finished = { [weak self] paths in
            guard let self else { return }
            for path in paths { await self.refresh(path) }
            if let repoModel = self.repoModel, paths.contains(repoModel.repo.path) { await repoModel.refresh() }
        }
        bulk = run
    }

    // MARK: Opening a folder

    /// Shows the repository each folder (or file) belongs to: the catalog's
    /// entry when it has one, otherwise as an opened repository.
    func open(external urls: [URL]) async {
        for item in urls {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: item.path, isDirectory: &isDirectory) else {
                openError = "“\(item.path)” does not exist."
                continue
            }
            let folder = isDirectory.boolValue ? item : item.deletingLastPathComponent()
            guard let top = await Repository.topLevel(of: folder) else {
                openError = "“\(folder.path)” is not inside a Git repository."
                continue
            }
            // A match above `top` is another repository that merely holds this one.
            let real = top.resolvingSymlinksInPath().path
            if let path = Opening.match(top, root: config.rootURL, in: repos),
               let repo = repo(path), url(for: repo)?.resolvingSymlinksInPath().path == real {
                selection = .repo(path)
                continue
            }
            opened.append(CatalogRepo(path: top.path, url: nil))
            saveOpened()
            repos = catalog + opened
            selection = .repo(top.path)
            await refresh(top.path)
        }
    }

    /// Takes an opened repository off the sidebar. Nothing on disk changes.
    func forget(_ repo: CatalogRepo) {
        guard repo.isOpened else { return }
        opened.removeAll { $0.path == repo.path }
        saveOpened()
        repos = catalog + opened
        snapshots[repo.path] = nil
        parked[repo.path] = nil
        dropMissingSelection()
    }

    // MARK: Opening elsewhere

    func open(_ url: URL) {
        let app = config.openIn.trimmingCharacters(in: .whitespaces)
        Task { _ = try? await Subprocess.run("/usr/bin/open", ["-a", app.isEmpty ? "Terminal" : app, url.path], in: nil) }
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// A set of git operations over several repos, shown before it runs and
/// while it runs.
@MainActor
@Observable
final class BulkRun: Identifiable {
    enum State: Equatable {
        case pending, running, done
        case failed(String)
    }

    struct Step: Identifiable {
        let repoPath: String
        let url: URL
        let summary: String
        let operations: [GitOperation]
        var state = State.pending

        var id: String { repoPath + "\u{0}" + summary }
    }

    let title: String
    let explanation: String
    let action: String
    private(set) var steps: [Step]
    private(set) var started = false
    private(set) var completed = false
    @ObservationIgnored var finished: (Set<String>) async -> Void = { _ in }

    init(title: String, explanation: String, action: String, steps: [Step]) {
        self.title = title
        self.explanation = explanation
        self.action = action
        self.steps = steps
    }

    var failures: Int { steps.filter { if case .failed = $0.state { return true } else { return false } }.count }

    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        guard !started else { return }
        task = Task { await run() }
    }

    /// Stops the steps running and skips the rest.
    func stop() {
        task?.cancel()
    }

    func run() async {
        guard !started else { return }
        started = true
        await withTaskGroup(of: (Int, State).self) { group in
            var next = 0
            var running = 0
            while next < steps.count || running > 0 {
                // At most four repositories at a time.
                if Task.isCancelled {
                    for index in next..<steps.count { steps[index].state = .failed("Not run: stopped.") }
                    next = steps.count
                }
                while running < 4, next < steps.count {
                    let index = next
                    let step = steps[index]
                    steps[index].state = .running
                    next += 1
                    running += 1
                    group.addTask {
                        // Every operation is tried, so one refusal does not
                        // hide what would have happened to the others.
                        var refusals: [String] = []
                        for operation in step.operations {
                            do {
                                try await Repository(url: step.url).run(operation)
                            } catch is CancellationError {
                                refusals.append("Stopped.")
                                break
                            } catch {
                                refusals.append(error.localizedDescription)
                            }
                        }
                        return (index, refusals.isEmpty ? .done : .failed(refusals.joined(separator: "\n")))
                    }
                }
                if let (index, state) = await group.next() {
                    steps[index].state = state
                    running -= 1
                }
            }
        }
        await finished(Set(steps.map(\.repoPath)))
        completed = true
    }
}
