import Foundation

/// A path with changes that are not committed, other than a conflict.
public struct ChangedFile: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        case modified, added, deleted, renamed, copied, typeChanged, untracked
    }

    /// How much of the change is in the index.
    public enum Staging: Sendable {
        case unstaged, partly, staged
    }

    public let path: String
    /// Where a renamed or copied file comes from.
    public let originalPath: String?
    public let kind: Kind
    public let staging: Staging

    public var id: String { path }

    public var title: String {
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
                files.append(ChangedFile(path: String(record.dropFirst(2)), originalPath: nil, kind: .untracked, staging: .unstaged))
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
        let index = xy.first ?? ".", tree = xy.last ?? "."
        // A file deleted from the working tree is gone, whatever was staged before.
        let letter = tree == "D" || index == "." ? tree : index
        let kind: ChangedFile.Kind
        switch letter {
        case "A": kind = .added
        case "D": kind = .deleted
        case "R": kind = .renamed
        case "C": kind = .copied
        case "T": kind = .typeChanged
        default: kind = .modified
        }
        let staging: ChangedFile.Staging = index == "." ? .unstaged : tree == "." ? .staged : .partly
        return ChangedFile(path: path, originalPath: original, kind: kind, staging: staging)
    }
}
