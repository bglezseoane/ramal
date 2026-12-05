import Testing
@testable import RamalCore

@Suite struct GraphTests {
    func commit(_ hash: String, _ parents: String...) -> Commit { Commit(hash: hash, parents: parents) }

    func layout(_ commits: [Commit]) -> [GraphRow] {
        var layout = GraphLayout()
        return layout.append(commits)
    }

    /// Every line leaving a row must be picked up further down: by the commit
    /// it leads to, or — when history is cut off — by nothing at all.
    func expectConsistent(_ rows: [GraphRow], sourceLocation: SourceLocation = #_sourceLocation) {
        for (index, row) in rows.enumerated() {
            for (parent, lane) in zip(row.commit.parents, row.outgoing) {
                guard let target = rows[(index + 1)...].first(where: { $0.commit.hash == parent }) else { continue }
                #expect(target.incoming.contains(lane), "\(row.commit.hash) → \(parent) lane \(lane)", sourceLocation: sourceLocation)
                for between in rows[(index + 1)...] {
                    if between.commit.hash == parent { break }
                    #expect(between.passing.contains(lane), "lane \(lane) broken at \(between.commit.hash)", sourceLocation: sourceLocation)
                }
            }
            #expect(row.outgoing.count == row.commit.parents.count, sourceLocation: sourceLocation)
            #expect(!row.passing.contains(row.lane), sourceLocation: sourceLocation)
        }
    }

    @Test func linearHistoryStaysInOneLane() {
        let rows = layout([commit("c", "b"), commit("b", "a"), commit("a")])
        #expect(rows.map(\.lane) == [0, 0, 0])
        #expect(rows.map(\.width) == [1, 1, 1])
        #expect(rows[0].incoming.isEmpty)
        #expect(rows[1].incoming == [0])
        #expect(rows[2].outgoing.isEmpty)
        expectConsistent(rows)
    }

    @Test func branchAndMergeUseTwoLanesThenOne() {
        // m merges f into main: m(b, f) · f(a) · b(a) · a
        let rows = layout([commit("m", "b", "f"), commit("f", "a"), commit("b", "a"), commit("a")])
        #expect(rows[0].lane == 0)
        #expect(rows[0].outgoing == [0, 1])
        #expect(rows[1].lane == 1)
        #expect(rows[1].passing == [0])
        #expect(rows[2].lane == 0)
        #expect(rows[3].lane == 0)
        #expect(rows[3].incoming == [0, 1])
        #expect(rows[3].width == 2)
        expectConsistent(rows)
    }

    @Test func twoBranchTipsShareAnAncestor() {
        let rows = layout([commit("x", "a"), commit("y", "a"), commit("a")])
        #expect(rows.map(\.lane) == [0, 1, 0])
        #expect(rows[1].outgoing == [0])
        #expect(rows[2].incoming == [0])
        expectConsistent(rows)
    }

    @Test func octopusMergeHasOneLanePerParent() {
        let rows = layout([commit("o", "a", "b", "c"), commit("a", "r"), commit("b", "r"), commit("c", "r"), commit("r")])
        #expect(rows[0].outgoing == [0, 1, 2])
        #expect(rows[4].incoming == [0])
        expectConsistent(rows)
    }

    @Test func unrelatedRootsGetTheirOwnLanes() {
        let rows = layout([commit("b2", "b1"), commit("a2", "a1"), commit("b1"), commit("a1")])
        #expect(rows.map(\.lane) == [0, 1, 0, 1])
        #expect(rows[3].passing.isEmpty)
        expectConsistent(rows)
    }

    @Test func firstParentStaysInItsLaneWhenTheWaitingLaneIsToTheRight() {
        // y waits for p in lane 1; z, in lane 0, keeps p in lane 0 and both meet at p.
        let rows = layout([commit("x", "q"), commit("y", "p"), commit("q"), commit("z", "p"), commit("p")])
        #expect(rows[3].lane == 0)
        #expect(rows[3].outgoing == [0])
        #expect(rows[4].incoming == [0, 1])
        #expect(rows[4].lane == 0)
        expectConsistent(rows)
    }

    @Test func freedLanesAreReused() {
        let rows = layout([commit("x", "a"), commit("y", "a"), commit("a", "r"), commit("z", "r"), commit("r")])
        #expect(rows[3].lane == 1)
        expectConsistent(rows)
    }

    @Test func pagingMatchesASinglePass() {
        let commits = [
            commit("m", "b", "f"), commit("f", "e"), commit("b", "a"), commit("e", "a"),
            commit("o", "a", "q"), commit("a", "r"), commit("q", "r"), commit("r"),
        ]
        let whole = layout(commits)
        var paged = GraphLayout()
        let pages = paged.append(Array(commits[..<3])) + paged.append(Array(commits[3...]))
        #expect(pages == whole)
        expectConsistent(whole)
    }

    @Test func parentsOutsideTheWindowStillGetLanes() {
        let rows = layout([commit("c", "missing1", "missing2")])
        #expect(rows[0].outgoing == [0, 1])
        #expect(rows[0].width == 2)
    }
}
