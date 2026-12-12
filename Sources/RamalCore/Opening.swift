import Foundation

/// Finding the repository a folder handed to the app belongs to.
public enum Opening {
    /// Path of the repo in `repos` located at `folder` or above it; the
    /// deepest one when repos are nested. Symlinks are resolved on both
    /// sides: a shell reports real folders, a catalog root is often a link.
    public static func match(_ folder: URL, root: URL?, in repos: [CatalogRepo]) -> String? {
        let target = components(folder)
        var best: (path: String, depth: Int)?
        for repo in repos {
            guard let location = repo.location(root: root) else { continue }
            let candidate = components(location)
            if candidate.count > best?.depth ?? 0, candidate.count <= target.count,
               target.prefix(candidate.count).elementsEqual(candidate) {
                best = (repo.path, candidate.count)
            }
        }
        return best?.path
    }

    static func components(_ url: URL) -> [String] {
        url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
    }
}
