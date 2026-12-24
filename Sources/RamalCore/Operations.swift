import Foundation

/// Everything the app can ask git to change. Each case maps to one command.
public enum GitOperation: Hashable, Sendable {
    case checkout(String)
    /// Creates a local tracking branch from `remote/branch` and switches to it.
    case checkoutRemote(String)
    case create(name: String, from: String, checkout: Bool)
    case rename(from: String, to: String)
    case delete(String, force: Bool)
    case deleteRemote(remote: String, branch: String)
    case setUpstream(branch: String, upstream: String)
    case fetch
    case pull
    /// Moves a branch that is not checked out up to its upstream, locally and
    /// only if that is a fast-forward.
    case fastForward(local: String, upstreamRef: String)
    /// Moves the checked-out branch up to `upstream`, only if that is a fast-forward.
    case fastForwardHead(upstream: String)
    /// `refspec` is `branch` or `local:remote`. Force is always with lease;
    /// `expected` pins the lease to the remote commit the user agreed to
    /// replace, so a fetch in between cannot make the lease pass.
    case push(refspec: String, remote: String, setUpstream: Bool, force: Bool, expected: String? = nil)
    case merge(String)
    case rebase(onto: String)
    case abortMerge
    case abortRebase
    case abortCherryPick
    case abortRevert
    case continueMerge
    case continueRebase
    case continueCherryPick
    case continueRevert
    /// Replaces a conflicted file with one side's version. Does not stage it.
    case takeSide(ConflictSide, path: String)
    /// Stages paths: for a conflicted one, that marks it resolved.
    case stage(paths: [String])
    /// Takes paths out of the index, leaving the working files alone.
    /// `hasHead` is false before the first commit, when there is no commit
    /// to restore the index from; it also makes git forget a path that was
    /// only meant to be added (`git add -N`).
    case unstage(paths: [String], hasHead: Bool)
    /// Throws away what is not staged in tracked paths.
    case discard(paths: [String])
    /// Commits what is staged. `amend` replaces the last commit instead.
    case commit(message: String, amend: Bool)
    /// Resolves a conflicted path by deleting it.
    case remove(path: String)
    /// Puts a resolved path back in conflict, markers and all.
    case restoreConflict(path: String)

    public var arguments: [String] {
        switch self {
        case .takeSide(let side, let path):
            return ["checkout", side == .ours ? "--ours" : "--theirs", "--"] + GitOperation.literal([path])
        case .stage(let paths):
            return ["add", "--"] + GitOperation.literal(paths)
        case .unstage(let paths, let hasHead):
            // `-f`: without it git refuses a file edited since it was staged. Only the index changes.
            return (hasHead ? ["restore", "--staged", "--"] : ["rm", "--cached", "-r", "-f", "--quiet", "--"])
                + GitOperation.literal(paths)
        case .discard(let paths):
            return ["restore", "--worktree", "--"] + GitOperation.literal(paths)
        case .commit(let message, let amend):
            // One argument, so a message that starts with a dash is not read as an option.
            return ["commit"] + (amend ? ["--amend"] : []) + ["--message=" + message]
        case .remove(let path):
            return ["rm", "--quiet", "--"] + GitOperation.literal([path])
        case .restoreConflict(let path):
            return ["checkout", "--merge", "--"] + GitOperation.literal([path])
        case .checkout(let branch):
            return ["switch", branch]
        case .checkoutRemote(let branch):
            return ["switch", "--track", branch]
        case .create(let name, let from, let checkout):
            // A typed name such as `-D` must never be read as an option.
            return checkout
                ? ["switch", "--no-track", "-c", name, from]
                : ["branch", "--no-track", "--end-of-options", name, from]
        case .rename(let from, let to):
            return ["branch", "-m", "--end-of-options", from, to]
        case .delete(let branch, let force):
            return ["branch", force ? "-D" : "-d", branch]
        case .deleteRemote(let remote, let branch):
            return ["push", remote, "--delete", branch]
        case .setUpstream(let branch, let upstream):
            return ["branch", "--set-upstream-to=" + upstream, branch]
        case .fetch:
            return ["fetch", "--all", "--prune"]
        case .pull:
            return ["pull"]
        case .fastForward(let local, let upstreamRef):
            return ["fetch", ".", upstreamRef + ":refs/heads/" + local]
        case .fastForwardHead(let upstream):
            return ["merge", "--ff-only", upstream]
        case .push(let refspec, let remote, let setUpstream, let force, let expected):
            var lease: [String] = []
            if force {
                let remoteBranch = refspec.split(separator: ":", omittingEmptySubsequences: false).last.map(String.init) ?? refspec
                lease = [expected.map { "--force-with-lease=refs/heads/\(remoteBranch):\($0)" } ?? "--force-with-lease"]
            }
            return ["push"] + (setUpstream ? ["--set-upstream"] : []) + lease + [remote, refspec]
        case .merge(let branch):
            // A full ref cannot be mistaken for a tag of the same name, but git
            // would then put the full ref in the message; write the usual one.
            for (prefix, kind) in [(Branch.localPrefix, "branch"), (Branch.remotePrefix, "remote-tracking branch")]
            where branch.hasPrefix(prefix) {
                return ["merge", "--no-edit", "-m", "Merge \(kind) '\(branch.dropFirst(prefix.count))'", branch]
            }
            return ["merge", "--no-edit", branch]
        case .rebase(let onto):
            return ["rebase", onto]
        case .abortMerge:
            return ["merge", "--abort"]
        case .abortRebase:
            return ["rebase", "--abort"]
        case .continueMerge:
            return ["merge", "--continue"]
        case .continueRebase:
            return ["rebase", "--continue"]
        case .abortCherryPick:
            return ["cherry-pick", "--abort"]
        case .abortRevert:
            return ["revert", "--abort"]
        case .continueCherryPick:
            return ["cherry-pick", "--continue"]
        case .continueRevert:
            return ["revert", "--continue"]
        }
    }

    /// Paths as git must read them: as names. Left alone, `[ab].txt` is a
    /// pattern that also matches `a.txt`, and `:!x` means everything but `x`,
    /// even after `--`.
    static func literal(_ paths: [String]) -> [String] {
        paths.map { ":(literal)" + $0 }
    }

    /// Whether the command talks to a remote.
    public var usesNetwork: Bool {
        switch self {
        case .fetch, .pull, .push, .deleteRemote: return true
        default: return false
        }
    }
}

/// An operation git stopped in the middle of, waiting for the user.
public enum InProgress: Hashable, Sendable {
    case merge
    case rebase
    case cherryPick
    case revert

    public var abort: GitOperation {
        switch self {
        case .merge: return .abortMerge
        case .rebase: return .abortRebase
        case .cherryPick: return .abortCherryPick
        case .revert: return .abortRevert
        }
    }

    public var proceed: GitOperation {
        switch self {
        case .merge: return .continueMerge
        case .rebase: return .continueRebase
        case .cherryPick: return .continueCherryPick
        case .revert: return .continueRevert
        }
    }

    /// What is under way, for a banner: "A merge is in progress".
    public var noun: String {
        switch self {
        case .merge: return "merge"
        case .rebase: return "rebase"
        case .cherryPick: return "cherry-pick"
        case .revert: return "revert"
        }
    }
}
