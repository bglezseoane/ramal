import Foundation

/// What a patch changes in one file.
public struct PatchFile: Identifiable, Hashable, Sendable {
    /// The new path; the old one for a deleted file.
    public let path: String
    /// The hunks; a line of git's for a binary file; empty when only the
    /// name or the mode changed.
    public let text: String
    public let added: Int
    public let removed: Int

    public var id: String { path }
}

public enum PatchFiles {
    /// The files of a `git show --patch` or `git diff` output. What comes
    /// before the first file, such as a `--stat` summary, is left out.
    public static func parse(_ patch: String) -> [PatchFile] {
        var lines = patch.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last == "" { lines.removeLast() }
        var files: [PatchFile] = []
        var section: [Substring] = []
        for line in lines {
            // Inside a hunk every line starts with a space, a sign or a backslash.
            if starts.contains(where: line.hasPrefix) {
                if !section.isEmpty { files.append(file(section)) }
                section = [line]
            } else if !section.isEmpty {
                section.append(line)
            }
        }
        if !section.isEmpty { files.append(file(section)) }
        return files
    }

    /// How a file starts: in a plain patch, and in the combined one of a merge.
    private static let starts = ["diff --git ", "diff --cc ", "diff --combined "]

    private static func file(_ lines: [Substring]) -> PatchFile {
        let hunks = lines.firstIndex { $0.hasPrefix("@@") } ?? lines.endIndex
        let header = lines[1..<hunks]
        var body = lines[hunks...]
        if body.isEmpty { body = header.filter { $0.hasPrefix("Binary files ") }[...] }
        // A merge has one column of signs per parent: `@@@` opens its hunks.
        let signs = max((lines[hunks...].first?.prefix { $0 == "@" }.count ?? 2) - 1, 1)

        let path = name(header, after: "+++ b/") ?? name(header, after: "--- a/") ?? name(header, after: "rename to ")
            ?? name(inFirstLine: lines[0])
        return PatchFile(
            path: path,
            text: body.map { $0 + "\n" }.joined(),
            added: lines[hunks...].count { $0.prefix(signs).contains("+") },
            removed: lines[hunks...].count { !$0.prefix(signs).contains("+") && $0.prefix(signs).contains("-") })
    }

    private static func name(_ header: ArraySlice<Substring>, after prefix: String) -> String? {
        guard let line = header.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        // Git ends the name with a tab when it has spaces.
        let name = line.dropFirst(prefix.count)
        return String(name.hasSuffix("\t") ? name.dropLast() : name)
    }

    /// `diff --git a/X b/X`: the only place the name is when just the mode
    /// changed or the file is binary, and then both halves are the same.
    private static func name(inFirstLine line: Substring) -> String {
        guard line.hasPrefix("diff --git ") else {
            return String(line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false).last ?? "")
        }
        let rest = line.dropFirst("diff --git a/".count)
        let half = rest.prefix(max((rest.count - 3) / 2, 0))
        if rest == half + " b/" + half { return String(half) }
        return rest.range(of: " b/", options: .backwards).map { String(rest[$0.upperBound...]) } ?? String(rest)
    }
}
