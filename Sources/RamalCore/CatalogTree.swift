import Foundation

/// A node of the catalog: a group (a folder of the manifest paths) or a repo.
public struct CatalogNode: Identifiable, Hashable, Sendable {
    /// Full path of the group or repo, unique in the tree.
    public let id: String
    public let name: String
    public let repo: CatalogRepo?
    public let children: [CatalogNode]

    public init(id: String, name: String, repo: CatalogRepo?, children: [CatalogNode]) {
        self.id = id
        self.name = name
        self.repo = repo
        self.children = children
    }

    public var isGroup: Bool { repo == nil }

    /// Every repo at or below this node.
    public var repos: [CatalogRepo] {
        if let repo { return [repo] }
        return children.flatMap(\.repos)
    }
}

public enum CatalogTree {
    /// Builds the tree from the repo paths: each path component is a group.
    /// Groups come first, then repos, both sorted case-insensitively.
    public static func build(_ repos: [CatalogRepo]) -> [CatalogNode] {
        build(repos.map { ($0.path.split(separator: "/").map(String.init)[...], $0) }, prefix: "")
    }

    private static func build(_ entries: [(ArraySlice<String>, CatalogRepo)], prefix: String) -> [CatalogNode] {
        var groups: [String: [(ArraySlice<String>, CatalogRepo)]] = [:]
        var leaves: [CatalogNode] = []
        for (components, repo) in entries {
            guard let first = components.first else { continue }
            if components.count == 1 {
                leaves.append(CatalogNode(id: repo.path, name: repo.name, repo: repo, children: []))
            } else {
                groups[first, default: []].append((components.dropFirst(), repo))
            }
        }
        let groupNodes = groups.map { name, children in
            let path = prefix.isEmpty ? name : prefix + "/" + name
            return CatalogNode(id: path + "/", name: name, repo: nil, children: build(children, prefix: path))
        }
        return groupNodes.sorted(by: byName) + leaves.sorted(by: byName)
    }

    private static func byName(_ a: CatalogNode, _ b: CatalogNode) -> Bool {
        a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
}
