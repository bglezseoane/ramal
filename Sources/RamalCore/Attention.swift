import Foundation

/// Why a local branch deserves a look.
public enum AttentionState: Hashable, Sendable {
    case uncommitted(Int)
    case ahead(Int)
    case behind(Int)
    case diverged(ahead: Int, behind: Int)
    case noUpstream
    case upstreamGone

    /// Coarse kind, for filtering and sorting.
    public enum Kind: Int, CaseIterable, Sendable {
        case uncommitted, diverged, ahead, behind, upstreamGone, noUpstream
    }

    public var kind: Kind {
        switch self {
        case .uncommitted: return .uncommitted
        case .ahead: return .ahead
        case .behind: return .behind
        case .diverged: return .diverged
        case .noUpstream: return .noUpstream
        case .upstreamGone: return .upstreamGone
        }
    }
}

public enum Attention {
    /// States of a local branch. Remote branches never need attention.
    /// Uncommitted changes belong to the checked-out branch only.
    public static func states(for branch: Branch, status: RepoStatus) -> [AttentionState] {
        guard !branch.isRemote else { return [] }
        var states: [AttentionState] = []
        if branch.isHead, status.changes > 0 {
            states.append(.uncommitted(status.changes))
        }
        if branch.upstreamRef == nil {
            states.append(.noUpstream)
        } else if branch.upstreamGone {
            states.append(.upstreamGone)
        } else if branch.ahead > 0, branch.behind > 0 {
            states.append(.diverged(ahead: branch.ahead, behind: branch.behind))
        } else if branch.ahead > 0 {
            states.append(.ahead(branch.ahead))
        } else if branch.behind > 0 {
            states.append(.behind(branch.behind))
        }
        return states
    }
}
