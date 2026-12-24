import Foundation

/// A path with changes that are not committed, other than a conflict.
public struct ChangedFile: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        case modified, added, deleted, renamed, copied, typeChanged, untracked
    }

    public let path: String
    /// Where a renamed or copied file comes from.
    public let originalPath: String?
    /// What the index holds against the last commit; nil when nothing is staged.
    public let staged: Kind?
    /// What the working tree holds against the index; `.untracked` for a path git does not know.
    public let unstaged: Kind?

    public var id: String { path }

    /// Whether the working file is the only copy of its content: git does
    /// not track it, or was only told it will be added (`git add -N`).
    /// Discarding such a file cannot restore anything; it removes the file.
    public var hasNoCopyInGit: Bool {
        staged == nil && (unstaged == .untracked || unstaged == .added)
    }

    public func title(of kind: Kind) -> String {
        switch kind {
        case .modified: return "modified"
        case .added: return "added"
        case .deleted: return "deleted"
        case .renamed: return "renamed from " + (originalPath ?? "another file")
        case .copied: return "copied from " + (originalPath ?? "another file")
        case .typeChanged: return "type changed"
        case .untracked: return "untracked"
        }
    }
}

public enum Changes {
    /// Parses `git status --porcelain=v2 -z`, the output `Conflicts.parse`
    /// reads the unmerged paths from.
    public static func parse(_ output: String) -> [ChangedFile] {
        var files: [ChangedFile] = []
        var records = output.split(separator: "\0", omittingEmptySubsequences: false)[...]
        while let record = records.popFirst() {
            if record.hasPrefix("1 ") {
                // 1 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <path>
                let fields = record.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                guard fields.count == 9 else { continue }
                files.append(file(String(fields[8]), from: nil, xy: fields[1]))
            } else if record.hasPrefix("2 ") {
                // 2 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <X><score> <path>, then the original path.
                let original = records.popFirst().map(String.init)
                let fields = record.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
                guard fields.count == 10 else { continue }
                files.append(file(String(fields[9]), from: original, xy: fields[1]))
            } else if record.hasPrefix("? ") {
                files.append(ChangedFile(path: String(record.dropFirst(2)), originalPath: nil, staged: nil, unstaged: .untracked))
            }
        }
        return files
    }

    /// The content of a file git does not know yet, as the lines a patch
    /// would add.
    public static func patch(ofNew text: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last == "" { lines.removeLast() }
        return lines.map { "+" + $0 + "\n" }.joined()
    }

    private static func file(_ path: String, from original: String?, xy: Substring) -> ChangedFile {
        ChangedFile(path: path, originalPath: original, staged: kind(xy.first ?? "."), unstaged: kind(xy.last ?? "."))
    }

    private static func kind(_ letter: Character) -> ChangedFile.Kind? {
        switch letter {
        case ".": return nil
        case "A": return .added
        case "D": return .deleted
        case "R": return .renamed
        case "C": return .copied
        case "T": return .typeChanged
        default: return .modified
        }
    }
}
