import Foundation
import Testing
@testable import RamalCore

@Suite struct RepoStatusTests {
    @Test func parsesBranchWithUpstreamAndChanges() {
        let output = """
            # branch.oid 1234567890abcdef
            # branch.head feature/sync
            # branch.upstream origin/feature/sync
            # branch.ab +2 -5
            1 .M N... 100644 100644 100644 aaa bbb file.txt
            2 R. N... 100644 100644 100644 aaa bbb R100 new.txt\told.txt
            u UU N... 100644 100644 100644 100644 aaa bbb ccc conflict.txt
            ? untracked.txt
            ! ignored.txt
            """
        let status = RepoStatus.parse(output)
        #expect(status.head == "feature/sync")
        #expect(!status.detached)
        #expect(!status.initial)
        #expect(status.oid == "1234567890abcdef")
        #expect(status.upstream == "origin/feature/sync")
        #expect(status.ahead == 2)
        #expect(status.behind == 5)
        #expect(status.changes == 4)
    }

    @Test func parsesRepoWithoutCommits() {
        let status = RepoStatus.parse("# branch.oid (initial)\n# branch.head main\n")
        #expect(status.initial)
        #expect(status.oid == nil)
        #expect(status.head == "main")
        #expect(status.upstream == nil)
        #expect(status.changes == 0)
    }

    @Test func parsesDetachedHead() {
        let status = RepoStatus.parse("# branch.oid abc\n# branch.head (detached)\n")
        #expect(status.detached)
        #expect(status.head == nil)
    }

    @Test func fileNamesWithUnicodeLineSeparatorsCountOnce() {
        let output = "# branch.head main\n? a\u{2028}b.txt\n? c\u{85}d.txt\n? e.txt\n"
        #expect(RepoStatus.parse(output).changes == 3)
    }

    @Test func emptyOutputIsCleanAndUnknown() {
        #expect(RepoStatus.parse("") == RepoStatus())
    }
}

@Suite struct BranchesTests {
    /// One line of `Branches.format`; the upstream's remote and remote ref
    /// default to what git prints for an `origin/<name>` upstream.
    func line(
        _ ref: String, _ hash: String, _ head: String, _ upstream: String, _ track: String, _ date: String, _ subject: String,
        symref: String = "", remote: String? = nil, remoteRef: String? = nil
    ) -> String {
        let tracked = upstream.hasPrefix("refs/remotes/origin/") ? String(upstream.dropFirst("refs/remotes/origin/".count)) : nil
        let remote = remote ?? (tracked == nil ? "" : "origin")
        let remoteRef = remoteRef ?? tracked.map { "refs/heads/" + $0 } ?? ""
        return [ref, hash, head, upstream, track, date, symref, remote, remoteRef, subject].joined(separator: "\u{1f}")
    }

    @Test func parsesTrackingStates() {
        let output = [
            line("refs/heads/main", "aaa", "*", "refs/remotes/origin/main", "[ahead 2, behind 5]", "1700000000", "Subject one"),
            line("refs/heads/only-ahead", "bbb", " ", "refs/remotes/origin/only-ahead", "[ahead 3]", "1700000001", "s"),
            line("refs/heads/only-behind", "ccc", " ", "refs/remotes/origin/only-behind", "[behind 7]", "1700000002", "s"),
            line("refs/heads/gone", "ddd", " ", "refs/remotes/origin/gone", "[gone]", "1700000003", "s"),
            line("refs/heads/local-only", "eee", " ", "", "", "1700000004", "s"),
        ].joined(separator: "\n")
        let branches = Branches.parse(output)
        #expect(branches.count == 5)

        let main = branches[0]
        #expect(main.name == "main")
        #expect(main.isHead)
        #expect(!main.isRemote)
        #expect(main.hash == "aaa")
        #expect(main.upstream == "origin/main")
        #expect(main.ahead == 2)
        #expect(main.behind == 5)
        #expect(!main.upstreamGone)
        #expect(main.date == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(main.subject == "Subject one")

        #expect((branches[1].ahead, branches[1].behind) == (3, 0))
        #expect((branches[2].ahead, branches[2].behind) == (0, 7))
        #expect(branches[3].upstreamGone)
        #expect(branches[3].upstream == "origin/gone")
        #expect(branches[4].upstream == nil)
        #expect(!branches[4].isHead)
    }

    @Test func parsesSlashedNamesAndOtherRemotes() {
        let output = [
            line("refs/heads/feature/a/b", "aaa", " ", "refs/remotes/upstream/dev/x", "", "1", "s",
                 remote: "upstream", remoteRef: "refs/heads/dev/x"),
            line("refs/remotes/upstream/dev/x", "bbb", " ", "", "", "1", "s"),
        ].joined(separator: "\n")
        let branches = Branches.parse(output, remotes: ["origin", "upstream"])
        #expect(branches[0].name == "feature/a/b")
        #expect(branches[0].remote == "upstream")
        #expect(branches[0].remoteBranchName == "dev/x")
        #expect(branches[1].isRemote)
        #expect(branches[1].name == "upstream/dev/x")
        #expect(branches[1].remote == "upstream")
        #expect(branches[1].remoteBranchName == "dev/x")
    }

    @Test func remoteNamesMayContainSlashes() {
        let output = [
            line("refs/heads/main", "aaa", "*", "refs/remotes/team/fork/main", "", "1", "s",
                 remote: "team/fork", remoteRef: "refs/heads/main"),
            line("refs/remotes/team/fork/main", "aaa", " ", "", "", "1", "s"),
            line("refs/remotes/team/other", "bbb", " ", "", "", "1", "s"),
        ].joined(separator: "\n")
        let branches = Branches.parse(output, remotes: ["team", "team/fork"])
        #expect(branches[0].remote == "team/fork")
        #expect(branches[0].remoteBranchName == "main")
        // The longest remote that prefixes the ref wins.
        #expect(branches[1].remote == "team/fork")
        #expect(branches[1].remoteBranchName == "main")
        #expect(branches[2].remote == "team")
        #expect(branches[2].remoteBranchName == "other")
    }

    @Test func localUpstreamHasNoRemote() {
        let output = line("refs/heads/topic", "aaa", "*", "refs/heads/main", "[ahead 1]", "1", "s",
                          remote: ".", remoteRef: "refs/heads/main")
        let topic = try! #require(Branches.parse(output).first)
        #expect(topic.upstream == "main")
        #expect(topic.hasLocalUpstream)
        #expect(topic.remote == nil)
        #expect(topic.ahead == 1)
    }

    @Test func remoteBranchNamedHEADIsKeptButTheSymrefIsNot() {
        let output = [
            line("refs/remotes/origin/HEAD", "aaa", " ", "", "", "1", "s", symref: "refs/remotes/origin/main"),
            line("refs/remotes/origin/feature/HEAD", "bbb", " ", "", "", "1", "s"),
        ].joined(separator: "\n")
        #expect(Branches.parse(output, remotes: ["origin"]).map(\.name) == ["origin/feature/HEAD"])
    }

    @Test func subjectWithUnicodeLineSeparatorIsNotCut() {
        let output = line("refs/heads/a", "aaa", " ", "", "", "1", "one\u{2028}two") + "\n"
            + line("refs/heads/b", "bbb", " ", "", "", "1", "s")
        #expect(Branches.parse(output).map(\.subject) == ["one\u{2028}two", "s"])
    }

    @Test func localBranchWithoutUpstreamUsesOwnNameOnRemote() {
        let branch = Branch(ref: "refs/heads/topic")
        #expect(branch.remote == nil)
        #expect(branch.remoteBranchName == "topic")
    }

    @Test func skipsRemoteHeadPointerAndMalformedLines() {
        let output = [
            line("refs/remotes/origin/HEAD", "aaa", " ", "", "", "1", "s", symref: "refs/remotes/origin/main"),
            "garbage",
            line("refs/remotes/origin/main", "aaa", " ", "", "", "1", "s"),
        ].joined(separator: "\n")
        #expect(Branches.parse(output).map(\.name) == ["origin/main"])
    }
}

@Suite struct TagsTests {
    private func line(_ ref: String, _ type: String, _ hash: String, _ peeledType: String = "", _ peeled: String = "") -> String {
        [ref, type, hash, peeledType, peeled].joined(separator: "\u{1f}")
    }

    @Test func pointsAnnotatedTagsAtTheirCommit() {
        let output = [
            line("refs/tags/v1.0", "commit", "aaa"),
            line("refs/tags/release/v2", "tag", "ttt", "commit", "bbb"),
        ].joined(separator: "\n") + "\n"
        let tags = Tags.parse(output)
        #expect(tags.map(\.name) == ["v1.0", "release/v2"])
        #expect(tags.map(\.hash) == ["aaa", "bbb"])
        #expect(tags[1].ref == "refs/tags/release/v2")
    }

    @Test func skipsTagsOfTreesAndBlobsAndMalformedLines() {
        let output = [
            line("refs/tags/tree", "tree", "aaa"),
            line("refs/tags/blob", "tag", "ttt", "blob", "bbb"),
            "garbage",
            line("refs/tags/ok", "commit", "ccc"),
        ].joined(separator: "\n")
        #expect(Tags.parse(output).map(\.name) == ["ok"])
    }
}

@Suite struct CommitsTests {
    @Test func parsesRecords() {
        let output = "h1\u{1f}p1 p2\u{1f}Ann\u{1f}1700000000\u{1f}Merge; with: odd | chars\u{1e}\n"
            + "h2\u{1f}\u{1f}Bob\u{1f}1600000000\u{1f}\u{1e}\n"
        let commits = Commits.parse(output)
        #expect(commits.count == 2)
        #expect(commits[0].hash == "h1")
        #expect(commits[0].parents == ["p1", "p2"])
        #expect(commits[0].author == "Ann")
        #expect(commits[0].date == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(commits[0].subject == "Merge; with: odd | chars")
        #expect(commits[1].parents.isEmpty)
        #expect(commits[1].subject == "")
    }

    @Test func subjectKeepsUnitSeparatorsAndLineSeparators() {
        let output = "h1\u{1f}\u{1f}Ann\u{1f}1\u{1f}a\u{1f}b\u{2028}c\u{1e}\n"
        #expect(Commits.parse(output).first?.subject == "a\u{1f}b\u{2028}c")
    }

    @Test func emptyOutputHasNoCommits() {
        #expect(Commits.parse("").isEmpty)
        #expect(Commits.parse("\n").isEmpty)
    }
}
