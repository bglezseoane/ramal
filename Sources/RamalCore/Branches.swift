import Foundation

/// A local or remote-tracking branch, from `git for-each-ref`.
public struct Branch: Identifiable, Hashable, Sendable {
    /// Full ref, e.g. `refs/heads/main` or `refs/remotes/origin/main`.
    public let ref: String
    public let isHead: Bool
    public let hash: String
    /// Full ref of the upstream, when one is configured.
    public let upstreamRef: String?
    public let ahead: Int
    public let behind: Int
    /// The configured upstream no longer exists.
    public let upstreamGone: Bool
    public let date: Date
    public let subject: String
    /// For a remote branch, its remote; for a local one, its upstream's remote
    /// as configured, `.` when the upstream is another local branch.
    let remoteName: String?
    /// For a local branch, the upstream branch's ref on its remote.
    let upstreamRemoteRef: String?

    public init(
        ref: String, isHead: Bool = false, hash: String = "", upstreamRef: String? = nil,
        ahead: Int = 0, behind: Int = 0, upstreamGone: Bool = false, date: Date = .distantPast, subject: String = "",
        remoteName: String? = nil, upstreamRemoteRef: String? = nil
    ) {
        self.ref = ref
        self.isHead = isHead
        self.hash = hash
        self.upstreamRef = upstreamRef
        self.ahead = ahead
        self.behind = behind
        self.upstreamGone = upstreamGone
        self.date = date
        self.subject = subject
        self.remoteName = remoteName
        self.upstreamRemoteRef = upstreamRemoteRef
    }

    /// The upstream is another local branch (`git branch -u main`): there is
    /// nothing to push to.
    public var hasLocalUpstream: Bool { !isRemote && remoteName == "." }

    public var id: String { ref }
    public var isRemote: Bool { ref.hasPrefix(Branch.remotePrefix) }

    /// `main` for a local branch, `origin/main` for a remote one.
    public var name: String { Branch.short(ref) }

    /// Upstream as git prints it, e.g. `origin/main`.
    public var upstream: String? { upstreamRef.map(Branch.short) }

    /// The remote of a remote branch, or of a local branch's upstream.
    public var remote: String? {
        if hasLocalUpstream { return nil }
        if let remoteName, !remoteName.isEmpty { return remoteName }
        // Without git's answer, guess: remote names rarely hold a slash.
        let source = isRemote ? ref : (upstreamRef ?? "")
        guard source.hasPrefix(Branch.remotePrefix) else { return nil }
        return source.dropFirst(Branch.remotePrefix.count).split(separator: "/").first.map(String.init)
    }

    /// Branch name on its remote: `main` for `origin/main`. For a local
    /// branch, the name of its upstream branch, or its own name.
    public var remoteBranchName: String {
        if !isRemote, !hasLocalUpstream, let upstreamRemoteRef, upstreamRemoteRef.hasPrefix(Branch.localPrefix) {
            return String(upstreamRemoteRef.dropFirst(Branch.localPrefix.count))
        }
        let source = isRemote ? ref : (upstreamRef ?? "")
        guard source.hasPrefix(Branch.remotePrefix), let remote else { return name }
        let prefix = Branch.remotePrefix + remote + "/"
        return source.hasPrefix(prefix) ? String(source.dropFirst(prefix.count)) : name
    }

    static let localPrefix = "refs/heads/"
    static let remotePrefix = "refs/remotes/"

    static func short(_ ref: String) -> String {
        for prefix in [localPrefix, remotePrefix] where ref.hasPrefix(prefix) {
            return String(ref.dropFirst(prefix.count))
        }
        return ref
    }
}

public enum Branches {
    static let separator: Character = "\u{1f}"

    /// The subject comes last, so a separator inside it cannot shift the other fields.
    public static let format = [
        "%(refname)", "%(objectname)", "%(HEAD)", "%(upstream)", "%(upstream:track)",
        "%(committerdate:unix)", "%(symref)", "%(upstream:remotename)", "%(upstream:remoteref)", "%(subject)",
    ].joined(separator: "%1f")

    public static let arguments = ["for-each-ref", "--format=" + format, "refs/heads", "refs/remotes"]

    /// `remotes` are the repo's remote names, used to tell where the remote
    /// part of `refs/remotes/<remote>/<branch>` ends when a name has a slash.
    public static func parse(_ output: String, remotes: [String] = []) -> [Branch] {
        let byLength = remotes.sorted { $0.count > $1.count }
        // Only `\n` ends a line: subjects may hold other Unicode line breaks.
        return output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 10 else { return nil }
            let ref = fields[0]
            // `refs/remotes/<remote>/HEAD` is a pointer to the default branch, not a branch.
            if !fields[6].isEmpty { return nil }
            let remoteName: String?
            if ref.hasPrefix(Branch.remotePrefix) {
                let rest = ref.dropFirst(Branch.remotePrefix.count)
                remoteName = byLength.first { rest.hasPrefix($0 + "/") }
            } else {
                remoteName = fields[7].isEmpty ? nil : fields[7]
            }
            let track = fields[4]
            return Branch(
                ref: ref,
                isHead: fields[2] == "*",
                hash: fields[1],
                upstreamRef: fields[3].isEmpty ? nil : fields[3],
                ahead: count("ahead", in: track),
                behind: count("behind", in: track),
                upstreamGone: track == "[gone]",
                date: Date(timeIntervalSince1970: TimeInterval(fields[5]) ?? 0),
                subject: fields[9...].joined(separator: String(separator)),
                remoteName: remoteName,
                upstreamRemoteRef: fields[8].isEmpty ? nil : fields[8]
            )
        }
    }

    /// Reads `N` out of `[ahead N, behind M]`.
    private static func count(_ word: String, in track: String) -> Int {
        let tokens = track.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .split(whereSeparator: { $0 == " " || $0 == "," })
        guard let index = tokens.firstIndex(where: { $0 == word }), index + 1 < tokens.count else { return 0 }
        return Int(tokens[index + 1]) ?? 0
    }
}
