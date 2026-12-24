import Foundation

/// A repository on disk. Every method runs the user's `git` there.
public struct Repository: Hashable, Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Whether `url` looks like a working tree (`.git` is a folder, or a file
    /// for linked worktrees and submodules).
    public static func exists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path)
    }

    public func status() async throws -> RepoStatus {
        RepoStatus.parse(try await Git.run(RepoStatus.arguments, in: url))
    }

    public func branches() async throws -> [Branch] {
        async let output = Git.run(Branches.arguments, in: url)
        async let remotes = remotes()
        return Branches.parse(try await output, remotes: try await remotes)
    }

    public func tags() async throws -> [Tag] {
        Tags.parse(try await Git.run(Tags.arguments, in: url))
    }

    public func remotes() async throws -> [String] {
        try await Git.run(["remote"], in: url).split(whereSeparator: \.isNewline).map(String.init)
    }

    /// A page of history, newest first. With `ref` it is the history of that
    /// ref; without, of every branch plus HEAD.
    public func commits(of ref: String? = nil, skip: Int = 0, limit: Int) async throws -> [Commit] {
        // `--no-show-signature`: `log.showSignature` would print lines into the records.
        var arguments = ["log", "--no-show-signature", "--no-color", "--date-order", "--skip=\(skip)", "-n", "\(limit)",
                         "--format=" + Commits.format]
        if let ref {
            arguments.append(ref)
        } else {
            arguments += ["--branches", "--remotes"]
            // HEAD is unborn in a repo without commits, and naming it would fail.
            if await hasHead() { arguments.append("HEAD") }
        }
        arguments.append("--")
        return Commits.parse(try await Git.run(arguments, in: url))
    }

    /// Summary and patch of a commit, as plain text.
    public func show(_ hash: String) async throws -> String {
        // `--no-color`: a user's `color.diff=always` outranks `color.ui=never`.
        try await Git.run(
            ["show", "--no-show-signature", "--no-color", "--format=", "--stat", "--patch"] + Repository.patchShape + [hash, "--"],
            in: url)
    }

    /// Keeps a patch in the shape `PatchFiles` reads, whatever `diff.noprefix`,
    /// `diff.mnemonicPrefix` or `diff.submodule` say.
    static let patchShape = ["--src-prefix=a/", "--dst-prefix=b/", "--submodule=short"]

    /// Number of commits reachable from a local branch and from no other
    /// branch, local or remote: what deleting it would lose.
    public func uniqueCommitCount(of branch: String) async throws -> Int {
        try await uniqueCommitCount(ofRef: "refs/heads/" + branch)
    }

    /// Number of commits reachable from `ref` (a full `refs/heads/…` or
    /// `refs/remotes/…` name) and from no other branch, local or remote.
    public func uniqueCommitCount(ofRef ref: String) async throws -> Int {
        // `--exclude` patterns are relative to the namespace `--branches` or `--remotes` lists.
        let short = ["refs/heads/", "refs/remotes/"].first { ref.hasPrefix($0) }.map { String(ref.dropFirst($0.count)) } ?? ref
        let output = try await Git.run(
            // `*/HEAD`: `refs/remotes/origin/HEAD` points at the default branch and would cover it.
            ["rev-list", "--count", ref, "--not", "--exclude=" + short, "--branches",
             "--exclude=" + short, "--exclude=*/HEAD", "--remotes"], in: url)
        // Deleting relies on this number: never read garbage as "nothing lost".
        guard let count = Int(output.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw GitError(command: "git rev-list", message: "Unexpected output from git rev-list: \(output)", status: 0)
        }
        return count
    }

    public func gitDirectory() async throws -> URL {
        let path = try await Git.run(["rev-parse", "--absolute-git-dir"], in: url)
        return URL(fileURLWithPath: path.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A merge or rebase stopped half-way, if any.
    public func inProgress() async -> InProgress? {
        guard let directory = try? await gitDirectory() else { return nil }
        let has = { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
        if has("rebase-merge") || has("rebase-apply") { return .rebase }
        if has("MERGE_HEAD") { return .merge }
        if has("CHERRY_PICK_HEAD") { return .cherryPick }
        if has("REVERT_HEAD") { return .revert }
        return nil
    }

    // MARK: Uncommitted changes

    /// The paths with changes that are not committed, in git's order.
    /// Paths in conflict are not among them: see `conflicts()`.
    public func changes() async throws -> [ChangedFile] {
        Changes.parse(try await Git.run(Conflicts.arguments, in: url))
    }

    /// One side of a change as a patch: what is staged, or what is not yet.
    /// A line of explanation when there is no text to show.
    public func diff(of file: ChangedFile, staged: Bool) async -> String {
        if !staged, file.unstaged == .untracked {
            if file.path.hasSuffix("/") { return "An untracked folder." }
            guard let data = try? Data(contentsOf: url.appendingPathComponent(file.path)),
                  data.count <= Repository.conflictTextLimit, let text = String(data: data, encoding: .utf8)
            else { return "A binary or very large file: its content is not shown." }
            return Changes.patch(ofNew: text)
        }
        var arguments = ["diff", "--no-color", "--no-ext-diff", "-M"] + Repository.patchShape
        if staged {
            // Before the first commit there is no HEAD to compare with, only the empty tree.
            arguments += ["--cached", await hasHead() ? "HEAD" : "4b825dc642cb6eb9a060e54bf8d69288fbee4904"]
        }
        // Only the index knows where a renamed file comes from.
        let paths = staged ? [file.originalPath, file.path].compactMap { $0 } : [file.path]
        do {
            return try await Git.run(arguments + ["--"] + GitOperation.literal(paths), in: url)
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Conflicts

    /// The paths in conflict, in git's order.
    public func conflicts() async throws -> [ConflictFile] {
        Conflicts.parse(try await Git.run(Conflicts.arguments, in: url))
    }

    /// Larger files are resolved whole or in an editor.
    public static let conflictTextLimit = 2_000_000

    /// The working file of a conflict as text, to look for its blocks; nil
    /// for what cannot be shown as text (a link, a binary, a huge file).
    public func conflictText(of file: ConflictFile) -> String? {
        guard file.isRegularFile,
              let data = try? Data(contentsOf: url.appendingPathComponent(file.path)),
              data.count <= Repository.conflictTextLimit
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Writes the resolved text over the working file, in place so its mode
    /// stays, and only if the file still holds `original`.
    public func writeResolved(_ text: String, to path: String, replacing original: String) throws {
        let file = url.appendingPathComponent(path)
        guard try Data(contentsOf: file) == Data(original.utf8) else { throw ConflictError.changedOnDisk(path) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(text.utf8))
    }

    /// The working tree `folder` belongs to; nil when it is not in one.
    public static func topLevel(of folder: URL) async -> URL? {
        guard let output = try? await Git.run(["rev-parse", "--show-toplevel"], in: folder) else { return nil }
        let path = output.hasSuffix("\n") ? String(output.dropLast()) : output
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }

    @discardableResult
    public func run(_ operation: GitOperation) async throws -> String {
        try await Git.run(operation.arguments, in: url, timeout: Git.localTimeout, network: operation.usesNetwork)
    }

    public static func clone(url remote: String, to destination: URL) async throws {
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await Git.run(["clone", "--", remote, destination.path], in: nil, network: true)
    }

    /// Whether there is a commit checked out: false in a repository without commits.
    public func hasHead() async -> Bool {
        (try? await Git.run(["rev-parse", "--quiet", "--verify", "HEAD^{commit}"], in: url)) != nil
    }

    /// The full message of a commit, without the newlines git ends it with.
    public func message(of revision: String) async throws -> String {
        let output = try await Git.run(["log", "--no-show-signature", "-1", "--format=%B", revision, "--"], in: url)
        return String(output.reversed().drop(while: \.isNewline).reversed())
    }

    /// Moves working files or folders to the Trash, where they can be
    /// recovered. Stops at the first one that cannot be moved.
    public func trash(_ paths: [String]) throws {
        for path in paths {
            try FileManager.default.trashItem(at: url.appendingPathComponent(path), resultingItemURL: nil)
        }
    }
}
