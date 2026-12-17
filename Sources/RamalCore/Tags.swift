import Foundation

/// A tag on a commit, from `git for-each-ref refs/tags`.
public struct Tag: Identifiable, Hashable, Sendable {
    /// Full ref, e.g. `refs/tags/v1.0`.
    public let ref: String
    /// The commit it names; for an annotated tag, the commit the tag object points at.
    public let hash: String

    public init(ref: String, hash: String) {
        self.ref = ref
        self.hash = hash
    }

    public var id: String { ref }
    public var name: String { ref.hasPrefix(Tags.prefix) ? String(ref.dropFirst(Tags.prefix.count)) : ref }
}

public enum Tags {
    static let prefix = "refs/tags/"

    /// `*` fields peel an annotated tag to the object it points at.
    public static let format = ["%(refname)", "%(objecttype)", "%(objectname)", "%(*objecttype)", "%(*objectname)"]
        .joined(separator: "%1f")

    /// Newest first.
    public static let arguments = ["for-each-ref", "--sort=-creatordate", "--format=" + format, "refs/tags"]

    /// Keeps only tags that end at a commit: those of trees or blobs have no row in the graph.
    public static func parse(_ output: String) -> [Tag] {
        output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 5 else { return nil }
            if fields[1] == "commit" { return Tag(ref: fields[0], hash: fields[2]) }
            if fields[1] == "tag", fields[3] == "commit" { return Tag(ref: fields[0], hash: fields[4]) }
            return nil
        }
    }
}
