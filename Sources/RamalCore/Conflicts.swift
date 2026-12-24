import Foundation

/// The two versions of a path in conflict. Git calls them "ours" and
/// "theirs", which swap meaning in a rebase; `title(during:)` names them by
/// what they are.
public enum ConflictSide: Hashable, Sendable {
    /// What is checked out: stage 2.
    case ours
    /// What is being brought in: stage 3.
    case theirs

    public func title(during progress: InProgress?) -> String {
        switch (progress, self) {
        case (.merge, .ours), (nil, .ours): return "Current branch"
        case (.merge, .theirs), (nil, .theirs): return "Being merged"
        case (_, .ours): return "Already applied"
        case (_, .theirs): return "Being applied"
        }
    }
}

/// A path git could not merge by itself.
public struct ConflictFile: Identifiable, Hashable, Sendable {
    /// The two letters git status gives an unmerged path.
    public enum Kind: String, Sendable {
        case bothModified = "UU"
        case bothAdded = "AA"
        case bothDeleted = "DD"
        case addedByUs = "AU"
        case addedByThem = "UA"
        case deletedByUs = "DU"
        case deletedByThem = "UD"
    }

    public let path: String
    public let kind: Kind
    public let hasOurs: Bool
    public let hasTheirs: Bool
    /// Not a symlink or a submodule in the working tree.
    public let isRegularFile: Bool

    public var id: String { path }

    public func has(_ side: ConflictSide) -> Bool {
        side == .ours ? hasOurs : hasTheirs
    }

    public var title: String {
        switch kind {
        case .bothModified: return "both modified"
        case .bothAdded: return "both added"
        case .bothDeleted: return "both deleted"
        case .addedByUs: return "added on one side only"
        case .addedByThem: return "added on one side only"
        case .deletedByUs: return "deleted on one side, modified on the other"
        case .deletedByThem: return "deleted on one side, modified on the other"
        }
    }

    /// Resolves the whole file with one side: its version, or no file at all
    /// when that side does not have it.
    public func resolution(taking side: ConflictSide) -> [GitOperation] {
        has(side) ? [.takeSide(side, path: path), .stage(paths: [path])] : [.remove(path: path)]
    }
}

public enum Conflicts {
    /// `-z`: paths come as they are, whatever characters they hold.
    public static let arguments = ["status", "--porcelain=v2", "-z"]

    public static func parse(_ output: String) -> [ConflictFile] {
        var files: [ConflictFile] = []
        var records = output.split(separator: "\0", omittingEmptySubsequences: false)[...]
        while let record = records.popFirst() {
            if record.hasPrefix("2 ") {
                // A rename is followed by its original path, which could look like anything.
                records = records.dropFirst()
            } else if record.hasPrefix("u ") {
                // u <XY> <sub> <m1> <m2> <m3> <mW> <h1> <h2> <h3> <path>
                let fields = record.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                guard fields.count == 11, let kind = ConflictFile.Kind(rawValue: String(fields[1])) else { continue }
                let present = { (hash: Substring) in hash.contains { $0 != "0" } }
                files.append(ConflictFile(
                    path: String(fields[10]), kind: kind, hasOurs: present(fields[8]), hasTheirs: present(fields[9]),
                    isRegularFile: fields[6] == "100644" || fields[6] == "100755"))
            }
        }
        return files
    }
}

public enum ConflictError: Error, LocalizedError, Equatable {
    case changedOnDisk(String)

    public var errorDescription: String? {
        switch self {
        case .changedOnDisk(let path):
            return "“\(path)” changed on disk since it was read, so it was not written. It has been read again; choose once more."
        }
    }
}
