import Foundation

/// The working tree and current branch of a repo, from
/// `git status --porcelain=v2 --branch`.
public struct RepoStatus: Equatable, Sendable {
    /// Current branch name; `nil` when detached.
    public var head: String?
    public var detached = false
    /// `true` when the repo has no commits yet.
    public var initial = false
    /// Hash of the checked-out commit; `nil` when there is none yet.
    public var oid: String?
    public var upstream: String?
    public var ahead = 0
    public var behind = 0
    /// Number of changed, conflicted or untracked paths.
    public var changes = 0
    /// How many of those are paths in conflict.
    public var conflicts = 0

    public init() {}

    public static let arguments = ["status", "--porcelain=v2", "--branch"]

    public static func parse(_ output: String) -> RepoStatus {
        var status = RepoStatus()
        // Only `\n` ends a line: file names may hold other Unicode line breaks.
        for line in output.split(separator: "\n") {
            if line.hasPrefix("# ") {
                let parts = line.dropFirst(2).split(separator: " ", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let value = String(parts[1])
                switch parts[0] {
                case "branch.oid":
                    status.initial = value == "(initial)"
                    status.oid = status.initial ? nil : value
                case "branch.head":
                    if value == "(detached)" { status.detached = true } else { status.head = value }
                case "branch.upstream":
                    status.upstream = value
                case "branch.ab":
                    for token in value.split(separator: " ") {
                        if token.hasPrefix("+") { status.ahead = Int(token.dropFirst()) ?? 0 }
                        if token.hasPrefix("-") { status.behind = Int(token.dropFirst()) ?? 0 }
                    }
                default:
                    break
                }
            } else if let first = line.first, "12u?".contains(first) {
                status.changes += 1
                if first == "u" { status.conflicts += 1 }
            }
        }
        return status
    }
}
