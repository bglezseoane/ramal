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
    case continueMerge
    case continueRebase

    public var arguments: [String] {
        switch self {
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
        }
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

    public var abort: GitOperation { self == .merge ? .abortMerge : .abortRebase }
    public var proceed: GitOperation { self == .merge ? .continueMerge : .continueRebase }
}
