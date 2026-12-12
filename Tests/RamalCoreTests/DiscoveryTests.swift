import Foundation
import Testing
@testable import RamalCore

@Suite struct DiscoveryTests {
    /// Builds folders under a fresh temporary root. A path ending in `/.git/`
    /// is a `.git` folder; one ending in `/.git` is a `.git` file, as in a
    /// linked worktree or a submodule.
    func tree(_ paths: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ramal-discovery-" + UUID().uuidString)
        for path in paths {
            let url = root.appendingPathComponent(path)
            if path.hasSuffix("/") {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try "gitdir: elsewhere\n".write(to: url, atomically: true, encoding: .utf8)
            }
        }
        return root
    }

    @Test func findsReposAtAnyDepthUpToTheLimit() throws {
        let root = try tree([
            "top/.git/",
            "work/app.git/.git/",
            "work/_archived/old/.git/",
            "home/linked/.git",
            "a/b/c/d/deep/.git/",
            "empty/folder/",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let repos = Discovery.repos(under: root)
        #expect(repos.map(\.path) == ["home/linked", "top", "work/_archived/old", "work/app.git"])
        #expect(repos.allSatisfy { $0.url == nil && $0.metadata.isEmpty })
        #expect(Discovery.repos(under: root, maxDepth: 5).map(\.path).contains("a/b/c/d/deep"))
    }

    @Test func doesNotLookInsideReposOrHiddenFolders() throws {
        let root = try tree([
            "outer/.git/",
            "outer/vendor/inner/.git/",
            ".cache/hidden/.git/",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(Discovery.repos(under: root).map(\.path) == ["outer"])
    }

    @Test func rootThatIsARepoOrMissingYieldsNothing() throws {
        let root = try tree([".git/"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(Discovery.repos(under: root).isEmpty)
        #expect(Discovery.repos(under: root.appendingPathComponent("nope")).isEmpty)
    }
}
