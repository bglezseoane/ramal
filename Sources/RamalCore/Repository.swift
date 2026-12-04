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
        Branches.parse(try await Git.run(Branches.arguments, in: url))
    }

    public func remotes() async throws -> [String] {
        try await Git.run(["remote"], in: url).split(whereSeparator: \.isNewline).map(String.init)
    }

    /// A page of history, newest first. With `ref` it is the history of that
    /// ref; without, of every branch plus HEAD.
    public func commits(of ref: String? = nil, skip: Int = 0, limit: Int) async throws -> [Commit] {
        var arguments = ["log", "--date-order", "--skip=\(skip)", "-n", "\(limit)", "--format=" + Commits.format]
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
        try await Git.run(["show", "--format=", "--stat", "--patch", hash, "--"], in: url)
    }

    /// Number of commits reachable from a local branch and from no other
    /// branch, local or remote: what deleting it would lose.
    public func uniqueCommitCount(of branch: String) async throws -> Int {
        let output = try await Git.run(
            ["rev-list", "--count", "refs/heads/" + branch, "--not", "--exclude=" + branch, "--branches", "--remotes"], in: url)
        return Int(output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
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
        return nil
    }

    @discardableResult
    public func run(_ operation: GitOperation) async throws -> String {
        try await Git.run(operation.arguments, in: url)
    }

    public static func clone(url remote: String, to destination: URL) async throws {
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await Git.run(["clone", "--", remote, destination.path], in: nil)
    }

    private func hasHead() async -> Bool {
        (try? await Git.run(["rev-parse", "--quiet", "--verify", "HEAD^{commit}"], in: url)) != nil
    }
}
