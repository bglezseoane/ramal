import Foundation

public enum Fuzzy {
    /// Scores `text` against `query` as a case-insensitive subsequence match.
    /// Returns `nil` when it does not match; higher is better. Runs of
    /// consecutive characters and matches at the start of a word score more,
    /// and shorter texts win ties.
    public static func score(_ query: String, in text: String) -> Int? {
        let needle = Array(query.lowercased().filter { !$0.isWhitespace })
        guard !needle.isEmpty else { return 0 }
        let haystack = Array(text.lowercased())

        var score = 0
        var next = 0
        var previousMatch = -2
        for (index, character) in haystack.enumerated() where next < needle.count && character == needle[next] {
            score += 10
            if index == previousMatch + 1 { score += 15 }
            if index == 0 || "/-_. ".contains(haystack[index - 1]) { score += 20 }
            previousMatch = index
            next += 1
        }
        guard next == needle.count else { return nil }
        return score - haystack.count
    }
}
