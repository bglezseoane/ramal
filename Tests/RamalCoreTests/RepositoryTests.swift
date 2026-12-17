import Foundation
import Testing
@testable import RamalCore

/// A scratch folder with a bare "remote" and a clone of it, removed on deinit.
final class Sandbox {
    let root: URL
    let remote: URL
    let work: URL
    var repo: Repository { Repository(url: work) }

    init() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ramal-tests-" + UUID().uuidString)
        remote = root.appendingPathComponent("remote.git")
        work = root.appendingPathComponent("work")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try await Git.run(["init", "--bare", "-b", "main", remote.path], in: root)
        try await Git.run(["init", "-b", "main", work.path], in: root)
        try await configure(work)
        try await Git.run(["remote", "add", "origin", remote.path], in: work)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func configure(_ directory: URL) async throws {
        for (key, value) in [("user.name", "Test"), ("user.email", "test@example.com"), ("commit.gpgsign", "false")] {
            try await Git.run(["config", key, value], in: directory)
        }
    }

    /// Writes `file` and commits it.
    func commit(_ message: String, file: String = "file.txt", content: String? = nil, in directory: URL? = nil) async throws {
        let directory = directory ?? work
        try (content ?? message).write(to: directory.appendingPathComponent(file), atomically: true, encoding: .utf8)
        try await Git.run(["add", "-A"], in: directory)
        try await Git.run(["commit", "-m", message], in: directory)
    }

    /// First commit on `main`, pushed with upstream set.
    func seed() async throws {
        try await commit("initial")
        try await repo.run(.push(refspec: "main", remote: "origin", setUpstream: true, force: false))
    }

    /// Adds a commit to `branch` on the remote through a second clone.
    func commitOnRemote(_ message: String, branch: String = "main") async throws {
        let other = root.appendingPathComponent("other-" + UUID().uuidString)
        try await Repository.clone(url: remote.path, to: other)
        try await configure(other)
        try await Git.run(["switch", branch], in: other)
        try await commit(message, file: "remote-\(message).txt", in: other)
        try await Git.run(["push", "origin", branch], in: other)
    }

    func branch(_ name: String) async throws -> Branch? {
        try await repo.branches().first { $0.name == name }
    }
}

@Suite struct RepositoryTests {
    @Test func emptyRepoLoadsWithoutCommits() async throws {
        let box = try await Sandbox()
        let status = try await box.repo.status()
        #expect(status.initial)
        #expect(status.head == "main")
        #expect(try await box.repo.branches().isEmpty)
        #expect(try await box.repo.commits(limit: 10).isEmpty)
        #expect(await box.repo.inProgress() == nil)
        #expect(Repository.exists(at: box.work))
        #expect(!Repository.exists(at: box.root))
    }

    @Test func pushSetsUpstreamAndTracksAheadBehind() async throws {
        let box = try await Sandbox()
        try await box.seed()
        var main = try #require(try await box.branch("main"))
        #expect(main.isHead)
        #expect(main.upstream == "origin/main")
        #expect(main.remote == "origin")
        #expect((main.ahead, main.behind) == (0, 0))

        try await box.commit("local work")
        try await box.commitOnRemote("theirs")
        try await box.repo.run(.fetch)
        main = try #require(try await box.branch("main"))
        #expect((main.ahead, main.behind) == (1, 1))
        let status = try await box.repo.status()
        #expect((status.ahead, status.behind) == (1, 1))
        #expect(try await box.repo.remotes() == ["origin"])
    }

    @Test func createsSwitchesRenamesAndDeletesBranches() async throws {
        let box = try await Sandbox()
        try await box.seed()

        try await box.repo.run(.create(name: "feature/a", from: "main", checkout: false))
        #expect(try await box.repo.status().head == "main")
        #expect(try await box.branch("feature/a")?.upstream == nil)

        try await box.repo.run(.checkout("feature/a"))
        #expect(try await box.repo.status().head == "feature/a")

        try await box.repo.run(.rename(from: "feature/a", to: "feature/b"))
        #expect(try await box.branch("feature/a") == nil)
        #expect(try await box.branch("feature/b")?.isHead == true)

        try await box.repo.run(.create(name: "topic", from: "origin/main", checkout: true))
        #expect(try await box.repo.status().head == "topic")
        #expect(try await box.branch("topic")?.upstream == nil)

        try await box.repo.run(.checkout("main"))
        try await box.repo.run(.delete("topic", force: false))
        #expect(try await box.branch("topic") == nil)
    }

    @Test func safeDeleteRefusesUnmergedWorkAndForceRemovesIt() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "wip", from: "main", checkout: true))
        try await box.commit("unmerged")
        try await box.repo.run(.checkout("main"))

        await #expect(throws: GitError.self) { try await box.repo.run(.delete("wip", force: false)) }
        #expect(try await box.branch("wip") != nil)

        try await box.repo.run(.delete("wip", force: true))
        #expect(try await box.branch("wip") == nil)
    }

    @Test func countsCommitsThatExistOnlyOnABranch() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "wip", from: "main", checkout: true))
        #expect(try await box.repo.uniqueCommitCount(of: "wip") == 0)
        try await box.commit("one", file: "1.txt")
        try await box.commit("two", file: "2.txt")
        #expect(try await box.repo.uniqueCommitCount(of: "wip") == 2)
        try await box.repo.run(.push(refspec: "wip", remote: "origin", setUpstream: true, force: false))
        #expect(try await box.repo.uniqueCommitCount(of: "wip") == 0)
    }

    @Test func countsCommitsThatExistOnlyOnARemoteBranch() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "wip", from: "main", checkout: true))
        try await box.commit("one", file: "1.txt")
        try await box.repo.run(.push(refspec: "wip", remote: "origin", setUpstream: true, force: false))
        // The local branch still holds the commit, so deleting the remote one loses nothing.
        #expect(try await box.repo.uniqueCommitCount(ofRef: "refs/remotes/origin/wip") == 0)

        try await box.repo.run(.checkout("main"))
        try await box.repo.run(.delete("wip", force: true))
        #expect(try await box.repo.uniqueCommitCount(ofRef: "refs/remotes/origin/wip") == 1)
        #expect(try await box.repo.uniqueCommitCount(ofRef: "refs/remotes/origin/main") == 0)
    }

    @Test func remoteWithASlashInItsNameIsResolved() async throws {
        let box = try await Sandbox()
        try await box.seed()
        let fork = box.root.appendingPathComponent("fork.git")
        try await Git.run(["init", "--bare", "-b", "main", fork.path], in: box.root)
        try await Git.run(["remote", "add", "team/fork", fork.path], in: box.work)
        try await box.repo.run(.push(refspec: "main", remote: "team/fork", setUpstream: true, force: false))

        let main = try #require(try await box.branch("main"))
        #expect(main.remote == "team/fork")
        #expect(main.remoteBranchName == "main")
        let tracking = try #require(try await box.branch("team/fork/main"))
        #expect(tracking.remote == "team/fork")
        #expect(tracking.remoteBranchName == "main")
    }

    @Test func remoteDefaultBranchCountIgnoresTheRemoteHeadPointer() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await Git.run(["remote", "set-head", "origin", "main"], in: box.work)
        try await box.commitOnRemote("theirs")
        try await box.repo.run(.fetch)
        #expect(try await box.repo.uniqueCommitCount(ofRef: "refs/remotes/origin/main") == 1)
    }

    @Test func historyAndPatchIgnoreUserDisplaySettings() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await Git.run(["config", "color.diff", "always"], in: box.work)
        try await Git.run(["config", "color.ui", "always"], in: box.work)
        try await Git.run(["config", "log.showSignature", "true"], in: box.work)
        let commits = try await box.repo.commits(limit: 5)
        #expect(commits.allSatisfy { $0.hash.count == 40 })
        let patch = try await box.repo.show(try #require(commits.first).hash)
        #expect(!patch.contains("\u{1b}"))
    }

    @Test func signedCommitsParseWhenSignaturesAreShown() async throws {
        let box = try await Sandbox()
        let key = box.root.appendingPathComponent("key")
        try await Subprocess.run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", key.path], in: box.root)
        let signers = box.root.appendingPathComponent("signers")
        let publicKey = try String(contentsOf: key.appendingPathExtension("pub"), encoding: .utf8)
        try ("test@example.com " + publicKey).write(to: signers, atomically: true, encoding: .utf8)
        for (name, value) in [("gpg.format", "ssh"), ("user.signingkey", key.path), ("commit.gpgsign", "true"),
                              ("gpg.ssh.allowedSignersFile", signers.path), ("log.showSignature", "true")] {
            try await Git.run(["config", name, value], in: box.work)
        }
        try await box.commit("signed")
        let commits = try await box.repo.commits(limit: 5)
        #expect(commits.map(\.subject) == ["signed"])
        #expect(commits.allSatisfy { $0.hash.count == 40 })
    }

    @Test func branchOperationsAreNotFooledByTagsOrLookalikeBranches() async throws {
        let box = try await Sandbox()
        try await box.seed()
        // A tag and a branch both called `release`, the tag on an older commit.
        try await Git.run(["tag", "release"], in: box.work)
        try await box.repo.run(.create(name: "release", from: "main", checkout: true))
        try await box.commit("release fix", file: "fix.txt")
        try await box.repo.run(.checkout("main"))
        try await box.repo.run(.merge("refs/heads/release"))
        #expect(try await box.repo.commits(of: "main", limit: 1).first?.subject == "release fix")

        // A local branch that looks like the remote-tracking one.
        try await box.commitOnRemote("theirs")
        try await box.repo.run(.fetch)
        try await Git.run(["branch", "origin/main", "refs/heads/release"], in: box.work)
        try await Git.run(["reset", "--hard", "HEAD~1"], in: box.work)
        try await box.repo.run(.fastForwardHead(upstream: "refs/remotes/origin/main"))
        #expect(try await box.repo.commits(of: "main", limit: 1).first?.subject == "theirs")
    }

    @Test func readsLightweightAndAnnotatedTagsAtTheirCommit() async throws {
        let box = try await Sandbox()
        try await box.seed()
        let first = try #require(try await box.repo.commits(limit: 1).first).hash
        try await Git.run(["tag", "light"], in: box.work)
        try await box.commit("second")
        let second = try #require(try await box.repo.commits(limit: 1).first).hash
        try await Git.run(["tag", "-a", "annotated", "-m", "note"], in: box.work)
        let tags = Dictionary(uniqueKeysWithValues: try await box.repo.tags().map { ($0.name, $0.hash) })
        #expect(tags == ["light": first, "annotated": second])
    }

    @Test func mergeOfAFullRefWritesTheUsualMessage() {
        #expect(GitOperation.merge("refs/heads/feature").arguments
            == ["merge", "--no-edit", "-m", "Merge branch 'feature'", "refs/heads/feature"])
        #expect(GitOperation.merge("refs/remotes/origin/x").arguments
            == ["merge", "--no-edit", "-m", "Merge remote-tracking branch 'origin/x'", "refs/remotes/origin/x"])
    }

    @Test func cherryPickAndRevertConflictsAreReported() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "other", from: "main", checkout: true))
        try await box.commit("theirs", content: "theirs")
        let theirs = try #require(try await box.branch("other")).hash
        try await box.repo.run(.checkout("main"))
        try await box.commit("ours", content: "ours")

        await #expect(throws: GitError.self) { try await Git.run(["cherry-pick", theirs], in: box.work) }
        #expect(await box.repo.inProgress() == .cherryPick)
        try await box.repo.run(.abortCherryPick)
        #expect(await box.repo.inProgress() == nil)

        let ours = try #require(try await box.branch("main")).hash
        try await box.commit("again", content: "again")
        await #expect(throws: GitError.self) { try await Git.run(["revert", "--no-edit", ours], in: box.work) }
        #expect(await box.repo.inProgress() == .revert)
        try await box.repo.run(InProgress.revert.abort)
        #expect(await box.repo.inProgress() == nil)
    }

    @Test func errorsNameTheGitSubcommand() async throws {
        let box = try await Sandbox()
        do {
            try await box.repo.run(.checkout("nope"))
            Issue.record("expected a refusal")
        } catch let error as GitError {
            #expect(error.command == "git switch nope")
        }
    }

    @Test func postCloneCommandsCannotPromptOrOpenAnEditor() async throws {
        let box = try await Sandbox()
        let output = try await Shell.run(
            Template.Rendered(command: "printf '%s %s' \"$GIT_TERMINAL_PROMPT\" \"$GIT_EDITOR\"", environment: [:]), in: box.work)
        #expect(output == "0 true")
    }

    @Test func fastForwardsTheCheckedOutBranch() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.commitOnRemote("theirs")
        try await box.repo.run(.fetch)
        try await box.repo.run(.fastForwardHead(upstream: "refs/remotes/origin/main"))
        #expect(try await box.branch("main")?.behind == 0)
    }

    @Test func refusalCarriesGitsOwnMessage() async throws {
        let box = try await Sandbox()
        try await box.seed()
        do {
            try await box.repo.run(.checkout("does-not-exist"))
            Issue.record("expected a refusal")
        } catch let error as GitError {
            #expect(error.message.contains("does-not-exist"))
            #expect(error.status != 0)
        }
    }

    @Test func checksOutRemoteBranchAsTrackingBranch() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "shared", from: "main", checkout: false))
        try await box.repo.run(.push(refspec: "shared", remote: "origin", setUpstream: false, force: false))
        try await box.repo.run(.delete("shared", force: true))

        try await box.repo.run(.checkoutRemote("origin/shared"))
        let shared = try #require(try await box.branch("shared"))
        #expect(shared.isHead)
        #expect(shared.upstream == "origin/shared")
    }

    @Test func setsUpstreamAndDetectsGoneUpstreamAfterRemoteDelete() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "temp", from: "main", checkout: false))
        try await box.repo.run(.push(refspec: "temp", remote: "origin", setUpstream: false, force: false))
        #expect(try await box.branch("temp")?.upstream == nil)

        try await box.repo.run(.setUpstream(branch: "temp", upstream: "origin/temp"))
        #expect(try await box.branch("temp")?.upstream == "origin/temp")

        try await box.repo.run(.deleteRemote(remote: "origin", branch: "temp"))
        let temp = try #require(try await box.branch("temp"))
        #expect(temp.upstreamGone)
        #expect(try await box.branch("origin/temp") == nil)
        #expect(Attention.states(for: temp, status: try await box.repo.status()) == [.upstreamGone])
    }

    @Test func fastForwardsABranchThatIsNotCheckedOut() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "elsewhere", from: "main", checkout: true))
        try await box.commitOnRemote("theirs")
        try await box.repo.run(.fetch)

        let before = try #require(try await box.branch("main"))
        #expect(before.behind == 1)
        try await box.repo.run(.fastForward(local: "main", upstreamRef: try #require(before.upstreamRef)))
        let after = try #require(try await box.branch("main"))
        #expect((after.ahead, after.behind) == (0, 0))
        #expect(try await box.repo.status().head == "elsewhere")
    }

    @Test func fastForwardRefusesDivergedBranch() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.commit("local work")
        try await box.repo.run(.create(name: "elsewhere", from: "main", checkout: true))
        try await box.commitOnRemote("theirs")
        try await box.repo.run(.fetch)

        let main = try #require(try await box.branch("main"))
        await #expect(throws: GitError.self) {
            try await box.repo.run(.fastForward(local: "main", upstreamRef: try #require(main.upstreamRef)))
        }
        #expect(try await box.branch("main")?.hash == main.hash)
    }

    @Test func pullBringsRemoteCommits() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.commitOnRemote("theirs")
        try await box.repo.run(.pull)
        #expect(try await box.repo.commits(limit: 10).map(\.subject) == ["theirs", "initial"])
    }

    @Test func forcePushWithLeaseRewritesRemoteBranch() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.commit("to be amended")
        try await box.repo.run(.push(refspec: "main", remote: "origin", setUpstream: false, force: false))
        try await Git.run(["commit", "--amend", "-m", "amended"], in: box.work)

        await #expect(throws: GitError.self) {
            try await box.repo.run(.push(refspec: "main", remote: "origin", setUpstream: false, force: false))
        }
        try await box.repo.run(.push(refspec: "main", remote: "origin", setUpstream: false, force: true))
        let main = try #require(try await box.branch("main"))
        #expect((main.ahead, main.behind) == (0, 0))
    }

    @Test func mergeConflictIsReportedAndCanBeAborted() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "other", from: "main", checkout: true))
        try await box.commit("theirs", content: "theirs")
        try await box.repo.run(.checkout("main"))
        try await box.commit("ours", content: "ours")

        await #expect(throws: GitError.self) { try await box.repo.run(.merge("other")) }
        #expect(await box.repo.inProgress() == .merge)
        #expect(try await box.repo.status().changes == 1)

        try await box.repo.run(.abortMerge)
        #expect(await box.repo.inProgress() == nil)
        #expect(try await box.repo.status().changes == 0)
    }

    @Test func mergeContinuesAfterResolvingWithoutOpeningAnEditor() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "other", from: "main", checkout: true))
        try await box.commit("theirs", content: "theirs")
        try await box.repo.run(.checkout("main"))
        try await box.commit("ours", content: "ours")
        _ = try? await box.repo.run(.merge("other"))

        try "resolved".write(to: box.work.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        try await Git.run(["add", "-A"], in: box.work)
        try await box.repo.run(.continueMerge)
        #expect(await box.repo.inProgress() == nil)
        #expect(try await box.repo.commits(limit: 1).first?.parents.count == 2)
    }

    @Test func rebaseConflictIsReportedAndCanBeAborted() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "other", from: "main", checkout: true))
        try await box.commit("theirs", content: "theirs")
        try await box.repo.run(.checkout("main"))
        try await box.commit("ours", content: "ours")
        try await box.repo.run(.checkout("other"))

        await #expect(throws: GitError.self) { try await box.repo.run(.rebase(onto: "main")) }
        #expect(await box.repo.inProgress() == .rebase)
        try await box.repo.run(.abortRebase)
        #expect(await box.repo.inProgress() == nil)
        #expect(try await box.repo.status().head == "other")
    }

    @Test func cleanMergeAndRebaseSucceed() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "feature", from: "main", checkout: true))
        try await box.commit("feature work", file: "feature.txt")
        try await box.repo.run(.checkout("main"))
        try await box.commit("main work", file: "main.txt")

        try await box.repo.run(.checkout("feature"))
        try await box.repo.run(.rebase(onto: "main"))
        #expect(try await box.repo.commits(of: "feature", limit: 5).map(\.subject) == ["feature work", "main work", "initial"])

        try await box.repo.run(.checkout("main"))
        try await box.repo.run(.merge("feature"))
        #expect(try await box.branch("main")?.hash == (try await box.branch("feature")?.hash))
    }

    @Test func detachedHeadStillLoads() async throws {
        let box = try await Sandbox()
        try await box.seed()
        let hash = try #require(try await box.branch("main")).hash
        try await Git.run(["switch", "--detach", hash], in: box.work)
        let status = try await box.repo.status()
        #expect(status.detached)
        #expect(status.head == nil)
        #expect(try await box.repo.branches().allSatisfy { !$0.isHead })
        #expect(try await box.repo.commits(limit: 5).count == 1)
    }

    @Test func historyPagesAndCoversAllBranches() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "side", from: "main", checkout: true))
        try await box.commit("side work", file: "side.txt")
        try await box.repo.run(.checkout("main"))

        let all = try await box.repo.commits(limit: 10)
        #expect(Set(all.map(\.subject)) == ["side work", "initial"])
        #expect(try await box.repo.commits(of: "main", limit: 10).map(\.subject) == ["initial"])
        #expect(try await box.repo.commits(skip: 1, limit: 10).count == 1)
        #expect(try await box.repo.commits(skip: 2, limit: 10).isEmpty)

        let rows = { var layout = GraphLayout(); return layout.append(all) }()
        #expect(rows.count == 2)
    }

    @Test func showReturnsThePatch() async throws {
        let box = try await Sandbox()
        try await box.seed()
        let hash = try #require(try await box.branch("main")).hash
        let patch = try await box.repo.show(hash)
        #expect(patch.contains("file.txt"))
        #expect(patch.contains("+initial"))
    }

    @Test func unicodeBranchNamesRoundTrip() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "función/ñ", from: "main", checkout: true))
        #expect(try await box.repo.status().head == "función/ñ")
        #expect(try await box.branch("función/ñ")?.isHead == true)
    }

    @Test func cloneCreatesParentFoldersAndFailsCleanlyOnBadURL() async throws {
        let box = try await Sandbox()
        try await box.seed()
        let destination = box.root.appendingPathComponent("deep/nested/clone.git")
        try await Repository.clone(url: box.remote.path, to: destination)
        #expect(Repository.exists(at: destination))
        #expect(try await Repository(url: destination).status().head == "main")

        await #expect(throws: GitError.self) {
            try await Repository.clone(url: box.root.appendingPathComponent("nope").path, to: box.root.appendingPathComponent("x"))
        }
    }

    @Test func shellRunsPostCloneCommandInTheClone() async throws {
        let box = try await Sandbox()
        try await Shell.run(Template.render("printf %s {NAME} > marker.txt", values: ["NAME": "it's here"]), in: box.work)
        let marker = try String(contentsOf: box.work.appendingPathComponent("marker.txt"), encoding: .utf8)
        #expect(marker == "it's here")
    }

    @Test func templateValuesStayInertEvenInsideQuotes() async throws {
        let box = try await Sandbox()
        let value = "$(touch pwned) `touch pwned2` \" ' ;"
        try await Shell.run(Template.render("printf %s \"{A}\" > marker.txt", values: ["A": value]), in: box.work)
        let marker = try String(contentsOf: box.work.appendingPathComponent("marker.txt"), encoding: .utf8)
        #expect(marker == value)
        #expect(!FileManager.default.fileExists(atPath: box.work.appendingPathComponent("pwned").path))
        #expect(!FileManager.default.fileExists(atPath: box.work.appendingPathComponent("pwned2").path))
    }

    @Test func optionLikeBranchNamesChangeNothing() async throws {
        let box = try await Sandbox()
        try await box.seed()
        try await box.repo.run(.create(name: "feature", from: "main", checkout: false))

        await #expect(throws: GitError.self) { try await box.repo.run(.create(name: "-D", from: "feature", checkout: false)) }
        await #expect(throws: GitError.self) { try await box.repo.run(.create(name: "-D", from: "feature", checkout: true)) }
        await #expect(throws: GitError.self) { try await box.repo.run(.rename(from: "feature", to: "-D")) }
        #expect(try await box.branch("feature") != nil)
        #expect(try await box.repo.status().head == "main")
    }

    @Test func forcePushIsRefusedWhenTheRemoteMovedAfterConfirming() async throws {
        let box = try await Sandbox()
        try await box.seed()
        let confirmed = try #require(try await box.branch("origin/main")).hash
        try await box.commit("mine")
        try await box.commitOnRemote("theirs")
        try await box.repo.run(.fetch)   // a fetch between confirming and pushing

        await #expect(throws: GitError.self) {
            try await box.repo.run(.push(refspec: "main", remote: "origin", setUpstream: false, force: true, expected: confirmed))
        }
        #expect(try await box.branch("origin/main")?.hash != confirmed)
        let remoteLog = try await Git.run(["log", "--format=%s", "main"], in: box.remote)
        #expect(remoteLog.contains("theirs"))
    }

    @Test func inheritedGitEnvironmentIsIgnored() {
        let environment = Subprocess.environment(
            base: ["PATH": "/usr/bin:/bin", "GIT_DIR": "/elsewhere", "GIT_WORK_TREE": "/w", "GIT_INDEX_FILE": "/i", "HOME": "/h"],
            extra: ["GIT_TERMINAL_PROMPT": "0"])
        #expect(environment["GIT_DIR"] == nil)
        #expect(environment["GIT_WORK_TREE"] == nil)
        #expect(environment["GIT_INDEX_FILE"] == nil)
        #expect(environment["HOME"] == "/h")
        #expect(environment["GIT_TERMINAL_PROMPT"] == "0")
        // Finder gives a minimal PATH: the usual install locations come before the system git.
        #expect(environment["PATH"] == "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin")
    }

    @Test func pathAlreadyListingInstallFoldersKeepsItsOrder() {
        let path = "/opt/homebrew/bin:/usr/bin:/usr/local/bin"
        #expect(Subprocess.environment(base: ["PATH": path], extra: [:])["PATH"] == path)
    }

    @Test func folderThatIsNotARepoFailsWithAnError() async throws {
        let box = try await Sandbox()
        let plain = box.root.appendingPathComponent("plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        #expect(!Repository.exists(at: plain))
    }
}
