import Foundation

/// One line of the commit graph. Lanes are column indexes; a row draws:
/// - `incoming`: lines from the top of those lanes into the commit's node,
/// - `passing`: lines straight through those lanes,
/// - `outgoing`: lines from the node to the bottom of those lanes.
public struct GraphRow: Identifiable, Hashable, Sendable {
    public let commit: Commit
    public let lane: Int
    public let incoming: [Int]
    public let passing: [Int]
    public let outgoing: [Int]

    public var id: String { commit.hash }

    /// Number of lanes this row needs to be drawn.
    public var width: Int {
        (([lane] + incoming + passing + outgoing).max() ?? 0) + 1
    }
}

/// Assigns lanes to commits listed newest first, children before parents.
/// It keeps its state, so history can be laid out one page at a time.
public struct GraphLayout: Sendable {
    /// For each lane, the hash of the commit it is waiting for.
    private var lanes: [String?] = []

    public init() {}

    public mutating func append(_ commits: [Commit]) -> [GraphRow] {
        commits.map { place($0) }
    }

    private mutating func place(_ commit: Commit) -> GraphRow {
        let incoming = lanes.indices.filter { lanes[$0] == commit.hash }
        for index in incoming { lanes[index] = nil }
        let lane = incoming.first ?? freeLane()
        let passing = lanes.indices.filter { lanes[$0] != nil }

        var outgoing: [Int] = []
        for (index, parent) in commit.parents.enumerated() {
            let waiting = lanes.firstIndex(of: parent)
            // The first parent continues in the commit's own lane, so a line
            // stays straight; it only joins a lane already waiting for that
            // parent when the lane lies to its left.
            if let waiting, index > 0 || waiting < lane {
                outgoing.append(waiting)
            } else {
                let target = index == 0 ? lane : freeLane()
                lanes[target] = parent
                outgoing.append(target)
            }
        }
        while lanes.last == .some(nil) { lanes.removeLast() }
        return GraphRow(commit: commit, lane: lane, incoming: incoming, passing: passing, outgoing: outgoing)
    }

    private mutating func freeLane() -> Int {
        if let free = lanes.firstIndex(of: nil) { return free }
        lanes.append(nil)
        return lanes.count - 1
    }
}
