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

        guard needle.count <= haystack.count else { return nil }

        // Best alignment, not the first one: best[i] is the top score with the
        // needle so far matched and its last character at haystack index i.
        var best = [Int?](repeating: nil, count: haystack.count)
        for (position, wanted) in needle.enumerated() {
            var next = [Int?](repeating: nil, count: haystack.count)
            var gapped: Int?   // best over best[..<index - 1]: previous match not adjacent
            for index in haystack.indices {
                if index >= 2, let earlier = best[index - 2] { gapped = max(gapped ?? earlier, earlier) }
                guard haystack[index] == wanted else { continue }
                var gain = 10
                if index == 0 || "/-_. ".contains(haystack[index - 1]) { gain += 20 }
                if position == 0 {
                    next[index] = gain
                    continue
                }
                let adjacent = index >= 1 ? best[index - 1].map { $0 + 15 } : nil
                if let previous = [gapped, adjacent].compactMap({ $0 }).max() { next[index] = previous + gain }
            }
            best = next
        }
        guard let score = best.compactMap({ $0 }).max() else { return nil }
        return score - haystack.count
    }
}
