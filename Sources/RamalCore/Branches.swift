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

    public init(
        ref: String, isHead: Bool = false, hash: String = "", upstreamRef: String? = nil,
        ahead: Int = 0, behind: Int = 0, upstreamGone: Bool = false, date: Date = .distantPast, subject: String = ""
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
    }

    public var id: String { ref }
    public var isRemote: Bool { ref.hasPrefix(Branch.remotePrefix) }

    /// `main` for a local branch, `origin/main` for a remote one.
    public var name: String { Branch.short(ref) }

    /// Upstream as git prints it, e.g. `origin/main`.
    public var upstream: String? { upstreamRef.map(Branch.short) }

    /// The remote of a remote branch, or of a local branch's upstream.
    public var remote: String? {
        let source = isRemote ? ref : (upstreamRef ?? "")
        guard source.hasPrefix(Branch.remotePrefix) else { return nil }
        return source.dropFirst(Branch.remotePrefix.count).split(separator: "/").first.map(String.init)
    }

    /// Branch name on its remote: `main` for `origin/main`. For a local
    /// branch, the name of its upstream branch, or its own name.
    public var remoteBranchName: String {
        let source = isRemote ? ref : (upstreamRef ?? "")
        guard source.hasPrefix(Branch.remotePrefix) else { return name }
        let parts = source.dropFirst(Branch.remotePrefix.count).split(separator: "/", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : name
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

    public static let format = [
        "%(refname)", "%(objectname)", "%(HEAD)", "%(upstream)", "%(upstream:track)",
        "%(committerdate:unix)", "%(subject)",
    ].joined(separator: "%1f")

    public static let arguments = ["for-each-ref", "--format=" + format, "refs/heads", "refs/remotes"]

    public static func parse(_ output: String) -> [Branch] {
        // Only `\n` ends a line: subjects may hold other Unicode line breaks.
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 7 else { return nil }
            let ref = fields[0]
            // `refs/remotes/<remote>/HEAD` is a pointer to the default branch, not a branch.
            if ref.hasPrefix(Branch.remotePrefix), ref.hasSuffix("/HEAD") { return nil }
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
                subject: fields[6...].joined(separator: String(separator))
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
