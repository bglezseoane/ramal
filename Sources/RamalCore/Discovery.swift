import Foundation

/// Finds the Git repositories under a folder, for a catalog without a manifest.
public enum Discovery {
    /// Repositories below `root`, as paths relative to it, sorted. A folder
    /// holding `.git` (a folder, or a file as in a linked worktree) is a repo
    /// and is not looked into. Hidden folders are skipped, and the search
    /// goes at most `maxDepth` folders down.
    public static func repos(under root: URL, maxDepth: Int = 4) -> [CatalogRepo] {
        var found: [String] = []
        func walk(_ folder: URL, _ path: [String]) {
            guard path.count < maxDepth else { return }
            let children = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? []
            for child in children {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
                let childPath = path + [child.lastPathComponent]
                if FileManager.default.fileExists(atPath: child.appendingPathComponent(".git").path) {
                    found.append(childPath.joined(separator: "/"))
                } else {
                    walk(child, childPath)
                }
            }
        }
        walk(root, [])
        return found.sorted().map { CatalogRepo(path: $0, url: nil) }
    }
}
