import Foundation

/// How to read a delimited manifest. A nil delimiter is detected from the
/// header. Empty column names mean "by position": the first column is the
/// path and the second, if any, the URL.
public struct ManifestFormat: Equatable, Sendable {
    public var delimiter: Character?
    public var pathColumn: String
    public var urlColumn: String

    public init(delimiter: Character? = nil, pathColumn: String = "", urlColumn: String = "") {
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
        isOpened ? "" : path.split(separator: "/").dropLast().joined(separator: "/")
    }

    /// First folder of `group`, or an empty string at the top level.
    public var topGroup: String {
        let parts = path.split(separator: "/")
        return parts.count > 1 && !isOpened ? String(parts[0]) : ""
    }

    /// In a group whose name starts with `_`, at any depth: the mark for
    /// repositories kept but set aside.
    public var isSetAside: Bool {
        group.split(separator: "/").contains { $0.hasPrefix("_") }
    }

    /// A repository outside the catalog, opened by its folder: its path is
    /// absolute, which a manifest or discovered path never is.
    public var isOpened: Bool { path.hasPrefix("/") }

    /// Where the repository is, or would be once cloned.
    public func location(root: URL?) -> URL? {
        isOpened ? URL(fileURLWithPath: path) : root?.appendingPathComponent(path)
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
    /// Delimiters tried when none is given, in order of preference on a tie.
    public static let candidates: [Character] = [",", ";", "\t", "|"]

    /// Parses a delimited text file whose first non-blank record is a header.
    /// Fields may be quoted as in CSV: a quoted field can hold the delimiter,
    /// line breaks, and `""` for a quote.
    public static func parse(_ text: String, format: ManifestFormat = ManifestFormat()) throws -> [CatalogRepo] {
        let records = Self.records(text, format.delimiter ?? detectDelimiter(text))
        guard let header = records.first else { throw ManifestError.empty }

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
        for var row in records.dropFirst() {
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
    public static func header(_ text: String, delimiter: Character?) -> [String] {
        records(text, delimiter ?? detectDelimiter(text)).first ?? []
    }

    /// The candidate found most often, outside quotes, in the first non-blank
    /// line; a comma when there is none (a single-column file).
    public static func detectDelimiter(_ text: String) -> Character {
        let line = text.split(whereSeparator: \.isNewline).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        var counts: [Character: Int] = [:]
        var quoted = false
        for character in line {
            if character == "\"" { quoted.toggle() } else if !quoted { counts[character, default: 0] += 1 }
        }
        var best = candidates[0]
        for candidate in candidates where counts[candidate, default: 0] > counts[best, default: 0] {
            best = candidate
        }
        return best
    }

    /// Whether a path stays below the root: no empty, `.` or `..` component.
    /// Clones and commands run there, so a row must not point outside it.
    static func isContained(_ path: String) -> Bool {
        !path.isEmpty && path.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }
    }

    /// Splits text into records of fields, dropping blank records. Unquoted
    /// fields are trimmed; quoted ones are kept as written. Lines are not
    /// trimmed as a whole: with a tab delimiter, a leading tab is an empty
    /// first field.
    static func records(_ text: String, _ delimiter: Character) -> [[String]] {
        var records: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var wasQuoted = false
        let characters = Array(text)

        func endField() {
            row.append(wasQuoted ? field : field.trimmingCharacters(in: .whitespaces))
            field = ""
            wasQuoted = false
        }
        func endRecord() {
            endField()
            if !row.allSatisfy(\.isEmpty) { records.append(row) }
            row = []
        }

        var index = 0
        while index < characters.count {
            let character = characters[index]
            if inQuotes {
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        field.append("\"")
                        index += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(character)
                }
            } else if character == delimiter {
                endField()
            } else if character.isNewline {
                endRecord()
            } else if character == "\"", !wasQuoted, field.trimmingCharacters(in: .whitespaces).isEmpty {
                inQuotes = true
                wasQuoted = true
                field = ""
            } else if wasQuoted, character.isWhitespace {
                // Spaces between a closing quote and the delimiter.
            } else {
                field.append(character)
            }
            index += 1
        }
        endRecord()
        return records
    }
}
