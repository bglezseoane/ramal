import AppKit
import Observation
import RamalCore
import SwiftUI

/// A patch ready to draw.
struct PatchText: Equatable {
    let text: AttributedString
    let truncated: Bool
}

/// What a commit changed in one file.
struct CommitFile: Identifiable {
    let file: PatchFile
    let patch: PatchText
    var id: String { file.path }
}

/// A commit with its message and its patch, file by file.
struct CommitDetail {
    let commit: Commit
    let message: String
    let files: [CommitFile]
}

/// One side of an uncommitted change: the staged one or the other.
struct ChangeKey: Hashable {
    let path: String
    let staged: Bool
}

/// A question that needs a name typed in.
enum Prompt: Identifiable {
    case newBranch(from: String)
    case rename(Branch)

    var id: String {
        switch self {
        case .newBranch(let from): return "new:" + from
        case .rename(let branch): return "rename:" + branch.ref
        }
    }
}

/// A destructive action waiting for a yes.
struct Confirmation: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let action: String
    let label: String
    let operations: [GitOperation]
    /// Paths git does not track, to move to the Trash before the operations.
    var trash: [String] = []
}

/// One branch dropped on another: merge or rebase?
struct BranchDrop: Identifiable {
    let source: Branch
    let target: Branch
    var id: String { source.ref + ">" + target.ref }
}

/// One open repository: its branches, history and the operations on them.
@MainActor
@Observable
final class RepoModel {
    static let pageSize = 400

    let repo: CatalogRepo
    let repository: Repository

    private(set) var status: RepoStatus
    private(set) var branches: [Branch]
    private(set) var refsByHash: [String: [Branch]] = [:]
    private(set) var tags: [Tag] = []
    private(set) var tagsByHash: [String: [Tag]] = [:]
    private(set) var remotes: [String] = []
    private(set) var rows: [GraphRow] = []
    private(set) var graphLanes = 1
    private(set) var hasMore = false
    private(set) var historyLoaded = false
    private(set) var inProgress: InProgress?
    /// Paths git could not merge, and those that were in that list earlier
    /// in this stop and have been resolved since.
    private(set) var conflicts: [ConflictFile] = []
    private(set) var resolvedPaths: [String] = []
    /// The blocks of the selected conflict, when its file has any, and the
    /// side chosen for each.
    private(set) var conflictDocument: ConflictDocument?
    private(set) var choices: [ConflictDocument.Choice?] = []
    private(set) var detail: CommitDetail?
    /// Paths with uncommitted changes, other than those in conflict.
    private(set) var changes: [ChangedFile] = []
    /// The patches of the changes unfolded in the commit panel.
    private(set) var patches: [ChangeKey: PatchText] = [:]
    private(set) var expanded: Set<ChangeKey> = []
    /// The commit message being written. It outlives the selection, and a
    /// commit git refuses.
    var draft = ""
    /// Replace the last commit instead of adding one.
    var amend = false {
        didSet { if amend != oldValue { amendChanged() } }
    }
    /// Label of the operation running, if any.
    private(set) var busy: String?
    /// What git said when it refused, verbatim.
    var error: String?

    var selectedBranch: String? {
        didSet { if selectedBranch != oldValue, onlySelectedBranch { Task { await reloadHistory() } } }
    }
    var onlySelectedBranch = false {
        didSet { if onlySelectedBranch != oldValue { Task { await reloadHistory() } } }
    }
    var selectedCommit: String? {
        didSet {
            guard selectedCommit != oldValue else { return }
            if selectedCommit != nil {
                changesSelected = false
                // The conflict would keep the detail column otherwise.
                selectedConflict = nil
            }
            loadDetail()
        }
    }
    /// Whether the row of uncommitted changes is the one selected: the
    /// commit panel is shown then.
    var changesSelected = false {
        didSet {
            guard changesSelected, !oldValue else { return }
            selectedCommit = nil
            selectedConflict = nil
        }
    }
    /// Path of the conflict shown in the detail column.
    var selectedConflict: String? {
        didSet {
            guard selectedConflict != oldValue else { return }
            if selectedConflict != nil { changesSelected = false }
            conflictSource = nil
            loadConflictDocument()
        }
    }
    var prompt: Prompt?
    var confirmation: Confirmation?
    var drop: BranchDrop?
    /// Set to scroll the graph to a commit.
    var scrollTarget: String?

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var layout = GraphLayout()
    @ObservationIgnored private var historyKey = ""
    @ObservationIgnored private var generation = 0
    /// Generation of the reload that produced `rows`. Observed, so the graph
    /// asks for the next page again when a reload replaces the rows.
    private(set) var rowsGeneration = 0
    @ObservationIgnored private var loadingMore = false
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var watcher: Watcher?
    @ObservationIgnored private var operationTask: Task<String?, Never>?
    /// The text `conflictDocument` was read from.
    @ObservationIgnored private var conflictSource: String?
    /// The message `amend` put in the draft, to take it back if untouched.
    @ObservationIgnored private var amendedMessage: String?

    init(repo: CatalogRepo, url: URL, status: RepoStatus, branches: [Branch], app: AppModel) {
        self.repo = repo
        self.repository = Repository(url: url)
        self.status = status
        self.branches = branches
        self.app = app
        self.refsByHash = Dictionary(grouping: branches, by: \.hash)
    }

    var head: Branch? { branches.first(where: \.isHead) }
    var localBranches: [Branch] { branches.filter { !$0.isRemote } }
    var headName: String { status.head ?? (status.oid.map { "detached at " + $0.prefix(7) } ?? "no commits") }

    /// Remote branches grouped by remote, in remote order.
    var remoteGroups: [(remote: String, branches: [Branch])] {
        Dictionary(grouping: branches.filter(\.isRemote), by: { $0.remote ?? "" })
            .sorted { $0.key < $1.key }
            .map { (remote: $0.key, branches: $0.value) }
    }

    func branch(_ ref: String?) -> Branch? {
        guard let ref else { return nil }
        return branches.first { $0.ref == ref }
    }

    func tag(_ ref: String?) -> Tag? {
        guard let ref else { return nil }
        return tags.first { $0.ref == ref }
    }

    // MARK: Loading

    func load() async {
        remotes = (try? await repository.remotes()) ?? []
        await refresh()
        if let directory = try? await repository.gitDirectory() {
            watcher = Watcher(path: directory.path) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.busy == nil else { return }
                    Task { await self.refresh() }
                }
            }
        }
    }

    /// Reads status and branches again, and history if any tip moved.
    /// One at a time: a refresh asked for while one runs makes it read again
    /// once it ends, so an older read never lands after a newer one.
    func refresh() async {
        if refreshing {
            refreshAgain = true
            return
        }
        refreshing = true
        defer { refreshing = false }
        repeat {
            refreshAgain = false
            await refreshOnce()
        } while refreshAgain
    }

    private func refreshOnce() async {
        guard let ticket = app?.beginRead() else { return }
        do {
            async let freshStatus = repository.status()
            async let freshBranches = repository.branches()
            async let freshTags = repository.tags()
            let (status, branches, tags) = try await (freshStatus, freshBranches, freshTags)
            let progress = await repository.inProgress()
            let conflicts = status.conflicts > 0 ? try await repository.conflicts() : []
            let changes = status.changes > status.conflicts ? try await repository.changes() : []
            if status != self.status { self.status = status }
            if branches != self.branches {
                self.branches = branches
                refsByHash = Dictionary(grouping: branches, by: \.hash)
            }
            if tags != self.tags {
                self.tags = tags
                tagsByHash = Dictionary(grouping: tags, by: \.hash)
            }
            if progress != inProgress { inProgress = progress }
            update(conflicts)
            update(changes)
            app?.update(repo.path, .ready(status, branches), readAt: ticket)

            let key = branches.map { $0.ref + $0.hash }.joined(separator: " ") + (status.oid ?? "")
            if key != historyKey || !historyLoaded {
                historyKey = key
                await reloadHistory()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var historyRef: String? {
        onlySelectedBranch ? selectedBranch : nil
    }

    func reloadHistory() async {
        generation += 1
        let current = generation
        let commits: [Commit]
        do {
            commits = try await repository.commits(of: historyRef, limit: RepoModel.pageSize)
        } catch {
            if current == generation { self.error = error.localizedDescription }
            return
        }
        guard current == generation else { return }
        layout = GraphLayout()
        rows = layout.append(commits)
        rowsGeneration = current
        graphLanes = min(rows.map(\.width).max() ?? 1, Theme.maxLanes)
        hasMore = commits.count == RepoModel.pageSize
        historyLoaded = true
        if let selectedCommit, !rows.contains(where: { $0.id == selectedCommit }) {
            self.selectedCommit = nil
        }
    }

    func loadMore() async {
        // Only page on top of rows that belong to the latest reload: while one
        // is pending, `rows.count` would be the wrong offset.
        guard hasMore, !loadingMore, rowsGeneration == generation else { return }
        loadingMore = true
        defer { loadingMore = false }
        let current = generation
        let commits: [Commit]
        do {
            commits = try await repository.commits(of: historyRef, skip: rows.count, limit: RepoModel.pageSize)
        } catch {
            if current == generation {
                self.error = error.localizedDescription
                hasMore = false
            }
            return
        }
        guard current == generation else { return }
        // A commit made between pages shifts `--skip`; never place a row twice.
        let placed = Set(rows.map(\.id))
        let more = layout.append(commits.filter { !placed.contains($0.hash) })
        rows += more
        graphLanes = min(max(graphLanes, more.map(\.width).max() ?? 1), Theme.maxLanes)
        hasMore = commits.count == RepoModel.pageSize
    }

    private func loadDetail() {
        guard let hash = selectedCommit, let commit = rows.first(where: { $0.id == hash })?.commit else {
            detail = nil
            return
        }
        if detail?.commit.hash != hash { detail = nil }
        Task {
            var patch = "", message = commit.subject
            do {
                async let shown = repository.show(hash)
                async let written = repository.message(of: hash)
                (patch, message) = try await (shown, written)
            } catch {
                if selectedCommit == hash { self.error = error.localizedDescription }
            }
            let files = await Task.detached { [patch] in
                PatchFiles.parse(patch).map { file -> CommitFile in
                    let (text, truncated) = Patch.attributed(file.text)
                    return CommitFile(file: file, patch: PatchText(text: text, truncated: truncated))
                }
            }.value
            if selectedCommit == hash {
                detail = CommitDetail(commit: commit, message: message, files: files)
            }
        }
    }

    /// Selects a commit, such as a branch tip or a tagged one, and scrolls the graph to it.
    func reveal(_ hash: String) {
        if rows.contains(where: { $0.id == hash }) {
            selectedCommit = hash
            scrollTarget = hash
        }
    }

    // MARK: Operations

    /// Runs operations in order, stopping at the first one git refuses.
    @discardableResult
    func perform(_ operations: [GitOperation], label: String) async -> Bool {
        guard busy == nil else { return false }
        busy = label
        error = nil
        let repository = repository
        // Its own task, so `stop()` can cancel it whoever started it.
        let task = Task { () -> String? in
            for operation in operations {
                do {
                    try await repository.run(operation)
                } catch is CancellationError {
                    return "Stopped: “\(label)” did not finish. Git may have left work half-done; check the branch and the banner."
                } catch {
                    return error.localizedDescription
                }
            }
            return nil
        }
        operationTask = task
        let failure = await task.value
        operationTask = nil
        error = failure
        busy = nil
        await refresh()
        return failure == nil
    }

    /// Stops the running operation: its git process gets SIGTERM, then SIGKILL.
    func stop() {
        operationTask?.cancel()
    }

    func run(_ operations: [GitOperation], label: String) {
        Task { await perform(operations, label: label) }
    }

    func fetch() {
        run([.fetch], label: "Fetching")
    }

    func checkout(_ branch: Branch) {
        if !branch.isRemote {
            run([.checkout(branch.name)], label: "Checking out \(branch.name)")
        } else if let local = localBranches.first(where: { $0.name == branch.remoteBranchName }) {
            run([.checkout(local.name)], label: "Checking out \(local.name)")
        } else {
            run([.checkoutRemote(branch.name)], label: "Checking out \(branch.remoteBranchName)")
        }
    }

    /// Pulls the checked-out branch, or fast-forwards another local branch.
    func pull(_ branch: Branch? = nil) {
        guard let branch = branch ?? head else {
            error = "No branch is checked out."
            return
        }
        if branch.isHead {
            run([.pull], label: "Pulling \(branch.name)")
        } else if let upstreamRef = branch.upstreamRef {
            run([.fetch, .fastForward(local: branch.name, upstreamRef: upstreamRef)], label: "Pulling \(branch.name)")
        } else {
            error = "“\(branch.name)” has no upstream to pull from."
        }
    }

    func push(_ branch: Branch? = nil) {
        guard let branch = branch ?? head, let operation = pushOperation(branch, force: false) else { return }
        run([operation], label: "Pushing \(branch.name)")
    }

    func confirmForcePush(_ branch: Branch) {
        // Pin the lease to the remote commit shown now, the one being agreed to.
        let expected = branch.upstreamRef.flatMap { self.branch($0)?.hash }
        guard let upstream = branch.upstream, let expected,
              let operation = pushOperation(branch, force: true, expected: expected) else { return }
        let lost = branch.behind == 1 ? "1 commit" : "\(branch.behind) commits"
        confirmation = Confirmation(
            title: "Force push “\(branch.name)” to \(upstream)?",
            message: branch.behind > 0
                ? "This replaces \(upstream) with your branch. The \(lost) on \(upstream) that you do not have will be removed from it. If someone pushed since your last fetch, git refuses."
                : "This replaces \(upstream) with your branch. If someone pushed since your last fetch, git refuses.",
            action: "Force Push", label: "Force pushing \(branch.name)", operations: [operation])
    }

    private func pushOperation(_ branch: Branch, force: Bool, expected: String? = nil) -> GitOperation? {
        // Pushing with `--set-upstream` would silently retarget a local upstream.
        if branch.hasLocalUpstream {
            error = "“\(branch.name)” tracks the local branch “\(branch.upstream ?? "")”, so there is no remote to push it to. Set an upstream on a remote first."
            return nil
        }
        if let remote = branch.remote, branch.upstreamRef != nil, !branch.upstreamGone {
            let refspec = branch.name == branch.remoteBranchName ? branch.name : branch.name + ":" + branch.remoteBranchName
            return .push(refspec: refspec, remote: remote, setUpstream: false, force: force, expected: expected)
        }
        guard let remote = remotes.contains("origin") ? "origin" : remotes.first else {
            error = "This repository has no remote to push to."
            return nil
        }
        return .push(refspec: branch.name, remote: remote, setUpstream: true, force: force)
    }

    func merge(_ branch: Branch) {
        run([.merge(branch.ref)], label: "Merging \(branch.name)")
    }

    func rebase(onto branch: Branch) {
        run([.rebase(onto: branch.ref)], label: "Rebasing onto \(branch.name)")
    }

    func setUpstream(_ branch: Branch, to upstream: Branch) {
        run([.setUpstream(branch: branch.name, upstream: upstream.ref)], label: "Setting upstream")
    }

    func create(name: String, from: String, checkout: Bool) {
        run([.create(name: name, from: from, checkout: checkout)], label: "Creating \(name)")
    }

    func rename(_ branch: Branch, to name: String) {
        run([.rename(from: branch.name, to: name)], label: "Renaming \(branch.name)")
    }

    /// Deletes a branch. Asks first when that would lose commits, and always
    /// for a branch on a remote.
    func delete(_ branch: Branch) {
        if branch.isRemote {
            guard let remote = branch.remote else { return }
            Task {
                let unique = try? await repository.uniqueCommitCount(ofRef: branch.ref)
                let lost: String
                switch unique {
                case 0: lost = "Every commit on it is also on another branch, so none is lost."
                case 1: lost = "It has 1 commit that is on no other branch; it will be lost."
                case let count?: lost = "It has \(count) commits that are on no other branch; they will be lost."
                case nil: lost = "Commits that exist only there will be lost."
                }
                confirmation = Confirmation(
                    title: "Delete “\(branch.remoteBranchName)” from \(remote)?",
                    message: "This removes the branch from the remote for everyone who uses it. " + lost,
                    action: "Delete from \(remote)", label: "Deleting \(branch.name)",
                    operations: [.deleteRemote(remote: remote, branch: branch.remoteBranchName)])
            }
            return
        }
        Task {
            let unique = (try? await repository.uniqueCommitCount(of: branch.name)) ?? 1
            if unique == 0 {
                await perform([.delete(branch.name, force: true)], label: "Deleting \(branch.name)")
            } else {
                let lost = unique == 1 ? "1 commit that exists" : "\(unique) commits that exist"
                confirmation = Confirmation(
                    title: "Delete “\(branch.name)”?",
                    message: "It has \(lost) on no other branch, local or remote. Deleting it discards them.",
                    action: "Delete Branch", label: "Deleting \(branch.name)",
                    operations: [.delete(branch.name, force: true)])
            }
        }
    }

    // MARK: Drag and drop

    func dropped(_ sourceRef: String, on target: Branch) {
        guard let source = branch(sourceRef), source.ref != target.ref else { return }
        drop = BranchDrop(source: source, target: target)
    }

    /// Merging needs the target checked out, so it must be a local branch.
    func canMerge(_ drop: BranchDrop) -> Bool { !drop.target.isRemote }
    /// Rebasing rewrites the source, so it must be a local branch.
    func canRebase(_ drop: BranchDrop) -> Bool { !drop.source.isRemote }

    func merge(_ drop: BranchDrop) {
        let switching: [GitOperation] = drop.target.isHead ? [] : [.checkout(drop.target.name)]
        run(switching + [.merge(drop.source.ref)], label: "Merging \(drop.source.name) into \(drop.target.name)")
    }

    func rebase(_ drop: BranchDrop) {
        let switching: [GitOperation] = drop.source.isHead ? [] : [.checkout(drop.source.name)]
        run(switching + [.rebase(onto: drop.target.ref)], label: "Rebasing \(drop.source.name) onto \(drop.target.name)")
    }

    // MARK: In progress

    func abort() {
        guard let inProgress else { return }
        resolvedPaths = []
        run([inProgress.abort], label: "Aborting")
    }

    func proceed() {
        guard let inProgress else { return }
        resolvedPaths = []
        run([inProgress.proceed], label: "Continuing")
    }

    // MARK: Conflicts

    var selectedConflictFile: ConflictFile? {
        conflicts.first { $0.path == selectedConflict }
    }

    var canResolveSelected: Bool {
        !choices.isEmpty && choices.allSatisfy { $0 != nil }
    }

    private func update(_ files: [ConflictFile]) {
        let paths = Set(files.map(\.path))
        let appeared = conflicts.isEmpty && !files.isEmpty
        var resolved = resolvedPaths + conflicts.map(\.path).filter { !resolvedPaths.contains($0) }
        resolved.removeAll { paths.contains($0) }
        // Once nothing is stopped, there is no conflict to put a path back in.
        if inProgress == nil, files.isEmpty { resolved = [] }
        if resolved != resolvedPaths { resolvedPaths = resolved }
        if files != conflicts { conflicts = files }

        if let selectedConflict, !paths.contains(selectedConflict) {
            self.selectedConflict = files.first?.path
        } else if selectedConflict == nil, appeared {
            selectedConflict = files.first?.path
        } else {
            loadConflictDocument()
        }
    }

    /// Reads the selected file again. Choices made so far are kept as long
    /// as the file has not changed.
    private func loadConflictDocument() {
        let text = selectedConflictFile.flatMap { repository.conflictText(of: $0) }
        guard text != conflictSource || (text == nil && conflictDocument != nil) else { return }
        conflictSource = text
        let document = text.map(ConflictDocument.parse)
        conflictDocument = document?.blocks.isEmpty == false ? document : nil
        choices = Array(repeating: nil, count: conflictDocument?.blocks.count ?? 0)
    }

    // MARK: Uncommitted changes

    var stagedFiles: [ChangedFile] { changes.filter { $0.staged != nil } }
    var unstagedFiles: [ChangedFile] { changes.filter { $0.unstaged != nil } }

    /// The row above the history that opens the commit panel. It stays
    /// with nothing to commit, as long as there is a commit to amend.
    var showsChangesRow: Bool { !changes.isEmpty || status.oid != nil }

    var canCommit: Bool {
        busy == nil && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (amend || !stagedFiles.isEmpty)
    }

    private func has(_ key: ChangeKey) -> Bool {
        changes.contains { $0.path == key.path && (key.staged ? $0.staged : $0.unstaged) != nil }
    }

    private func update(_ files: [ChangedFile]) {
        if files != changes { changes = files }
        if changesSelected, !showsChangesRow { changesSelected = false }
        let gone = expanded.filter { !has($0) }
        if !gone.isEmpty {
            expanded.subtract(gone)
            for key in gone { patches[key] = nil }
        }
        // A file may have been edited since its patch was read.
        for key in expanded { loadPatch(key) }
    }

    /// Unfolds or folds the patch of one side of a change.
    func toggle(_ key: ChangeKey) {
        if expanded.remove(key) != nil {
            patches[key] = nil
        } else {
            expanded.insert(key)
            loadPatch(key)
        }
    }

    private func loadPatch(_ key: ChangeKey) {
        guard let file = changes.first(where: { $0.path == key.path }) else { return }
        Task {
            let patch = await repository.diff(of: file, staged: key.staged)
            let (text, truncated) = await Task.detached {
                // Only the hunks, as in a commit: the row already names the file.
                // What is not a patch (an untracked file, a note) is shown whole.
                Patch.attributed(PatchFiles.parse(patch).first?.text ?? patch)
            }.value
            let fresh = PatchText(text: text, truncated: truncated)
            if expanded.contains(key), patches[key] != fresh { patches[key] = fresh }
        }
    }

    func stage(_ file: ChangedFile) {
        run([.stage(paths: [file.path])], label: "Staging \(file.path)")
    }

    func unstage(_ file: ChangedFile) {
        // Git needs both names to take a rename out of the index.
        let paths = [file.originalPath, file.path].compactMap { $0 }
        run([.unstage(paths: paths, hasHead: status.oid != nil)], label: "Unstaging \(file.path)")
    }

    /// Only the paths listed: `git add --all` would also take files in
    /// conflict, marking them resolved, and files the list never showed.
    func stageAll() {
        run([.stage(paths: unstagedFiles.map(\.path))], label: "Staging everything")
    }

    func unstageAll() {
        let paths = stagedFiles.flatMap { [$0.originalPath, $0.path].compactMap { $0 } }
        run([.unstage(paths: paths, hasHead: status.oid != nil)], label: "Unstaging everything")
    }

    /// What makes git forget the paths it was only told will be added.
    private func forgetting(_ files: [ChangedFile]) -> [GitOperation] {
        let paths = files.filter { $0.unstaged == .added }.map(\.path)
        return paths.isEmpty ? [] : [.unstage(paths: paths, hasHead: false)]
    }

    /// Asks before throwing away what is not staged in a file.
    func discard(_ file: ChangedFile) {
        if file.hasNoCopyInGit {
            confirmation = Confirmation(
                title: "Move “\(file.path)” to the Trash?",
                message: "Git holds no copy of it, so the Trash will be the only one.",
                action: "Move to Trash", label: "Discarding \(file.path)", operations: forgetting([file]), trash: [file.path])
        } else {
            confirmation = Confirmation(
                title: "Discard the changes in “\(file.path)”?",
                message: "The unstaged changes in this file will be lost. What is staged stays.",
                action: "Discard", label: "Discarding \(file.path)", operations: [.discard(paths: [file.path])])
        }
    }

    /// Asks before throwing away everything that is not staged.
    func discardAll() {
        let copyless = unstagedFiles.filter(\.hasNoCopyInGit)
        let untracked = copyless.map(\.path)
        let tracked = unstagedFiles.filter { !$0.hasNoCopyInGit }.map(\.path)
        guard !untracked.isEmpty || !tracked.isEmpty else { return }
        var parts: [String] = []
        if !tracked.isEmpty {
            parts.append("The unstaged changes in \(tracked.count == 1 ? "1 file" : "\(tracked.count) files") will be lost.")
        }
        if !untracked.isEmpty {
            parts.append(untracked.count == 1
                ? "1 new file or folder will go to the Trash." : "\(untracked.count) new files or folders will go to the Trash.")
        }
        parts.append("What is staged stays.")
        confirmation = Confirmation(
            title: "Discard all unstaged changes?", message: parts.joined(separator: " "),
            action: "Discard All", label: "Discarding changes",
            operations: (tracked.isEmpty ? [] : [.discard(paths: tracked)]) + forgetting(copyless), trash: untracked)
    }

    /// Carries out what a confirmation asked for.
    func confirmed(_ confirmation: Confirmation) {
        Task {
            if !confirmation.trash.isEmpty {
                do {
                    try repository.trash(confirmation.trash)
                } catch {
                    self.error = error.localizedDescription
                    await refresh()
                    return
                }
            }
            if confirmation.operations.isEmpty {
                await refresh()
            } else {
                await perform(confirmation.operations, label: confirmation.label)
            }
        }
    }

    /// Commits what is staged with the draft as message. The draft is kept
    /// when git, or a hook, refuses.
    func commit() {
        guard canCommit else { return }
        let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let amending = amend
        Task {
            guard await perform([.commit(message: message, amend: amending)], label: amending ? "Amending" : "Committing")
            else { return }
            amendedMessage = nil
            draft = ""
            amend = false
            if changes.isEmpty, let oid = status.oid { reveal(oid) }
        }
    }

    private func amendChanged() {
        if amend {
            guard draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            Task {
                guard let message = try? await repository.message(of: "HEAD"), amend,
                      draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { return }
                draft = message
                amendedMessage = message
            }
        } else if let amendedMessage, draft == amendedMessage {
            draft = ""
            self.amendedMessage = nil
        }
    }

    func take(_ side: ConflictSide, for file: ConflictFile) {
        run(file.resolution(taking: side), label: "Resolving \(file.path)")
    }

    /// Stages the file as it is. Asks first when it still has markers.
    func markResolved(_ file: ConflictFile) {
        let blocks = repository.conflictText(of: file).map { ConflictDocument.parse($0).blocks.count } ?? 0
        guard blocks > 0 else {
            run([.stage(paths: [file.path])], label: "Resolving \(file.path)")
            return
        }
        confirmation = Confirmation(
            title: "Mark “\(file.path)” as resolved?",
            message: "It still has \(blocks == 1 ? "1 conflict block" : "\(blocks) conflict blocks") with the markers git wrote. They would stay in the file as they are.",
            action: "Mark Resolved", label: "Resolving \(file.path)", operations: [.stage(paths: [file.path])])
    }

    /// Picks a side for a block; picking it again takes the choice back.
    func choose(_ choice: ConflictDocument.Choice, block: Int) {
        guard choices.indices.contains(block) else { return }
        choices[block] = choices[block] == choice ? nil : choice
    }

    /// Writes the selected file with the chosen sides and stages it.
    func resolveSelected() {
        guard busy == nil, let file = selectedConflictFile, let document = conflictDocument, let source = conflictSource,
              let text = document.resolved(choices.compactMap { $0 })
        else { return }
        do {
            try repository.writeResolved(text, to: file.path, replacing: source)
        } catch {
            self.error = error.localizedDescription
            loadConflictDocument()
            return
        }
        run([.stage(paths: [file.path])], label: "Resolving \(file.path)")
    }

    func restoreConflict(_ path: String) {
        run([.restoreConflict(path: path)], label: "Restoring the conflict in \(path)")
    }

    func openFile(_ path: String) {
        NSWorkspace.shared.open(repository.url.appendingPathComponent(path))
    }

    func openElsewhere() {
        app?.open(repository.url)
    }

    func revealInFinder() {
        app?.reveal(repository.url)
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

enum Patch {
    static let lineLimit = 3000

    /// Colours a patch line by line. Long patches are cut at `lineLimit`.
    static func attributed(_ patch: String) -> (AttributedString, Bool) {
        let lines = patch.split(separator: "\n", omittingEmptySubsequences: false)
        let truncated = lines.count > lineLimit
        var result = AttributedString()
        for line in lines.prefix(lineLimit) {
            var piece = AttributedString(line + "\n")
            if line.hasPrefix("diff --git") {
                piece.inlinePresentationIntent = .stronglyEmphasized
            } else if line.hasPrefix("@@") {
                piece.foregroundColor = .purple
            } else if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("index ") {
                piece.foregroundColor = .secondary
            } else if line.hasPrefix("+") {
                piece.backgroundColor = Color.green.opacity(0.16)
            } else if line.hasPrefix("-") {
                piece.backgroundColor = Color.red.opacity(0.16)
            }
            result += piece
        }
        return (result, truncated)
    }
}
