import Foundation

/// How to read a delimited manifest. Empty column names mean "by position":
/// the first column is the path and the second, if any, the URL.
public struct ManifestFormat: Equatable, Sendable {
    public var delimiter: Character
    public var pathColumn: String
    public var urlColumn: String

    public init(delimiter: Character = ";", pathColumn: String = "", urlColumn: String = "") {
        self.delimiter = delimiter
        self.pathColumn = pathColumn
        self.urlColumn = urlColumn
    }
}

public struct MetadataField: Hashable, Sendable {
    public let key: String
    public let value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

/// One row of the manifest: a repository the user keeps track of, cloned or not.
public struct CatalogRepo: Identifiable, Hashable, Sendable {
    /// Path relative to the catalog root, as written in the manifest.
    public let path: String
    public let url: String?
    /// Every other column of the row, in manifest order.
    public let metadata: [MetadataField]

    public init(path: String, url: String?, metadata: [MetadataField] = []) {
        self.path = path
        self.url = url
        self.metadata = metadata
    }

    public var id: String { path }

    /// Last path component without a trailing `.git`.
    public var name: String {
        let last = path.split(separator: "/").last.map(String.init) ?? path
        return last.hasSuffix(".git") && last.count > 4 ? String(last.dropLast(4)) : last
    }

    /// Path without the final component, or an empty string at the top level.
    public var group: String {
        path.split(separator: "/").dropLast().joined(separator: "/")
    }

    /// First folder of `group`, or an empty string at the top level.
    public var topGroup: String {
        let parts = path.split(separator: "/")
        return parts.count > 1 ? String(parts[0]) : ""
    }

    /// All columns by name, for templates.
    public func values(pathColumn: String, urlColumn: String) -> [String: String] {
        var values = Dictionary(metadata.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        values[pathColumn] = path
        values[urlColumn] = url ?? ""
        return values
    }
}

public enum ManifestError: Error, Equatable, LocalizedError {
    case empty
    case missingColumn(String)

    public var errorDescription: String? {
        switch self {
        case .empty: return "The manifest has no header row."
        case .missingColumn(let name): return "The manifest has no column named “\(name)”."
        }
    }
}

public enum Manifest {
    /// Parses a delimited text file whose first non-blank line is a header.
    public static func parse(_ text: String, format: ManifestFormat = ManifestFormat()) throws -> [CatalogRepo] {
        // Lines are not trimmed as a whole: with a tab delimiter, a leading tab
        // is an empty first field. Each field is trimmed instead.
        let lines = text.split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let headerLine = lines.first else { throw ManifestError.empty }
        let header = fields(headerLine, format.delimiter)

        let pathIndex: Int
        if format.pathColumn.isEmpty {
            pathIndex = 0
        } else if let index = header.firstIndex(of: format.pathColumn) {
            pathIndex = index
        } else {
            throw ManifestError.missingColumn(format.pathColumn)
        }

        let urlIndex: Int?
        if format.urlColumn.isEmpty {
            urlIndex = header.count > 1 ? (pathIndex == 1 ? 0 : 1) : nil
        } else if let index = header.firstIndex(of: format.urlColumn) {
            urlIndex = index
        } else {
            throw ManifestError.missingColumn(format.urlColumn)
        }

        var seen = Set<String>()
        var repos: [CatalogRepo] = []
        for line in lines.dropFirst() {
            var row = fields(line, format.delimiter)
            if row.count < header.count {
                row += Array(repeating: "", count: header.count - row.count)
            }
            let path = row[pathIndex].trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            guard isContained(path), seen.insert(path).inserted else { continue }
            let url = urlIndex.map { row[$0] }.flatMap { $0.isEmpty ? nil : $0 }
            let metadata = header.indices
                .filter { $0 != pathIndex && $0 != urlIndex }
                .map { MetadataField(key: header[$0], value: row[$0]) }
            repos.append(CatalogRepo(path: path, url: url, metadata: metadata))
        }
        return repos
    }

    /// Header names of a manifest, for the settings UI.
    public static func header(_ text: String, delimiter: Character) -> [String] {
        let first = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        return first.map { fields($0, delimiter) } ?? []
    }

    /// Whether a path stays below the root: no empty, `.` or `..` component.
    /// Clones and commands run there, so a row must not point outside it.
    static func isContained(_ path: String) -> Bool {
        !path.isEmpty && path.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }
    }

    private static func fields(_ line: String, _ delimiter: Character) -> [String] {
        line.split(separator: delimiter, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
