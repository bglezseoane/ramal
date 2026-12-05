import Foundation

public struct Commit: Identifiable, Hashable, Sendable {
    public let hash: String
    public let parents: [String]
    public let author: String
    public let date: Date
    public let subject: String

    public init(hash: String, parents: [String] = [], author: String = "", date: Date = .distantPast, subject: String = "") {
        self.hash = hash
        self.parents = parents
        self.author = author
        self.date = date
        self.subject = subject
    }

    public var id: String { hash }
    public var shortHash: String { String(hash.prefix(7)) }
}

public enum Commits {
    /// Fields end with a unit separator and records with a record separator,
    /// so no subject can break the framing.
    public static let format = "%H%x1f%P%x1f%an%x1f%at%x1f%s%x1e"

    public static func parse(_ output: String) -> [Commit] {
        output.split(separator: "\u{1e}").compactMap { record in
            let fields = record.trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
                .split(separator: "\u{1f}", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 5, !fields[0].isEmpty else { return nil }
            return Commit(
                hash: fields[0],
                parents: fields[1].split(separator: " ").map(String.init),
                author: fields[2],
                date: Date(timeIntervalSince1970: TimeInterval(fields[3]) ?? 0),
                subject: fields[4]
            )
        }
    }
}
