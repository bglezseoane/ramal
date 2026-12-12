import Foundation

/// A file with conflict markers, as git writes it: plain text and blocks
/// holding the two sides. Read from the working file, so it shows what an
/// editor would, whatever `merge.conflictStyle` is.
public struct ConflictDocument: Equatable, Sendable {
    public struct Block: Equatable, Sendable {
        /// What git wrote after the markers: a branch, a commit, `HEAD`.
        public let oursLabel: String
        public let theirsLabel: String
        /// Lines without their `\n`; a `\r` stays, so line endings survive.
        public let ours: [String]
        public let theirs: [String]
        /// Line of the opening marker in the file, from 1.
        public let startLine: Int
        /// Up to `contextLines` lines of plain text around the block.
        public internal(set) var before: [String]
        public internal(set) var after: [String]
    }

    public enum Choice: Hashable, Sendable {
        case ours
        case theirs
        /// Ours, then theirs.
        case both
    }

    enum Piece: Equatable, Sendable {
        case text([String])
        case block(Int)
    }

    public static let contextLines = 3

    public let blocks: [Block]
    let pieces: [Piece]

    /// Only `\n` ends a line, and a block must be complete and in order:
    /// anything else, such as a `=======` under a heading, is plain text.
    public static func parse(_ text: String) -> ConflictDocument {
        enum State { case outside, ours, base, theirs }
        // Split as bytes: to a String, "\r\n" is one character and not a "\n".
        let lines = text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        var blocks: [Block] = []
        var pieces: [Piece] = []
        var plain: [String] = []
        var state = State.outside
        /// The lines of the block being read, to put back if it never ends.
        var pending: [String] = []
        var start = 0
        var oursLabel = ""
        var ours: [String] = []
        var theirs: [String] = []

        func open(_ line: String, _ label: String, at index: Int) {
            plain += pending
            (pending, start, oursLabel, ours, theirs, state) = ([line], index + 1, label, [], [], .ours)
        }

        for (index, line) in lines.enumerated() {
            let marker = marker(line)
            if state == .outside {
                if let marker, marker.kind == "<" { open(line, marker.label, at: index) } else { plain.append(line) }
                continue
            }
            switch (state, marker?.kind) {
            case (_, "<"):
                open(line, marker?.label ?? "", at: index)
            case (.ours, "|"):
                pending.append(line)
                state = .base
            case (.ours, "="), (.base, "="):
                pending.append(line)
                state = .theirs
            case (.theirs, ">"):
                if !plain.isEmpty { pieces.append(.text(plain)) }
                pieces.append(.block(blocks.count))
                blocks.append(Block(
                    oursLabel: oursLabel, theirsLabel: marker?.label ?? "", ours: ours, theirs: theirs, startLine: start,
                    before: plain.suffix(contextLines), after: []))
                (plain, pending, state) = ([], [], .outside)
            case (.ours, ">"), (.base, ">"):
                plain += pending + [line]
                (pending, state) = ([], .outside)
            default:
                pending.append(line)
                if state == .ours { ours.append(line) } else if state == .theirs { theirs.append(line) }
            }
        }
        plain += pending
        if !plain.isEmpty { pieces.append(.text(plain)) }

        for (position, piece) in pieces.enumerated() {
            guard case .block(let index) = piece, position + 1 < pieces.count, case .text(var following) = pieces[position + 1]
            else { continue }
            // The empty "line" after the file's last newline is not one.
            if position + 2 == pieces.count, following.last == "" { following.removeLast() }
            blocks[index].after = Array(following.prefix(contextLines))
        }
        return ConflictDocument(blocks: blocks, pieces: pieces)
    }

    /// The file with each block replaced by the chosen lines; nil unless
    /// there is exactly one choice per block.
    public func resolved(_ choices: [Choice]) -> String? {
        guard choices.count == blocks.count else { return nil }
        let lines = pieces.flatMap { piece -> [String] in
            switch piece {
            case .text(let lines):
                return lines
            case .block(let index):
                switch choices[index] {
                case .ours: return blocks[index].ours
                case .theirs: return blocks[index].theirs
                case .both: return blocks[index].ours + blocks[index].theirs
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    /// A marker is seven of the same character, then the end of the line or
    /// a space and a label.
    static func marker(_ line: String) -> (kind: Character, label: String)? {
        guard let kind = line.first, "<|=>".contains(kind) else { return nil }
        var rest = line[...]
        if rest.hasSuffix("\r") { rest = rest.dropLast() }
        guard rest.prefix(7).count == 7, rest.prefix(7).allSatisfy({ $0 == kind }) else { return nil }
        rest = rest.dropFirst(7)
        if rest.isEmpty { return (kind, "") }
        guard rest.first == " " else { return nil }
        return (kind, rest.dropFirst().trimmingCharacters(in: .whitespaces))
    }
}
