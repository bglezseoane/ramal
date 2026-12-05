import Testing
@testable import RamalCore

@Suite struct AttentionTests {
    func status(changes: Int = 0) -> RepoStatus {
        var status = RepoStatus()
        status.changes = changes
        return status
    }

    let upstream = "refs/remotes/origin/b"

    @Test func cleanTrackedBranchNeedsNothing() {
        #expect(Attention.states(for: Branch(ref: "refs/heads/b", isHead: true, upstreamRef: upstream), status: status()).isEmpty)
    }

    @Test func reportsEachTrackingState() {
        #expect(Attention.states(for: Branch(ref: "refs/heads/b", upstreamRef: upstream, ahead: 2), status: status()) == [.ahead(2)])
        #expect(Attention.states(for: Branch(ref: "refs/heads/b", upstreamRef: upstream, behind: 5), status: status()) == [.behind(5)])
        #expect(Attention.states(for: Branch(ref: "refs/heads/b", upstreamRef: upstream, ahead: 1, behind: 3), status: status())
            == [.diverged(ahead: 1, behind: 3)])
        #expect(Attention.states(for: Branch(ref: "refs/heads/b", upstreamRef: upstream, upstreamGone: true), status: status())
            == [.upstreamGone])
        #expect(Attention.states(for: Branch(ref: "refs/heads/b"), status: status()) == [.noUpstream])
    }

    @Test func uncommittedChangesBelongToTheHeadBranchOnly() {
        let dirty = status(changes: 3)
        #expect(Attention.states(for: Branch(ref: "refs/heads/b", isHead: true, upstreamRef: upstream, ahead: 1), status: dirty)
            == [.uncommitted(3), .ahead(1)])
        #expect(Attention.states(for: Branch(ref: "refs/heads/b", upstreamRef: upstream), status: dirty).isEmpty)
    }

    @Test func remoteBranchesNeverNeedAttention() {
        #expect(Attention.states(for: Branch(ref: "refs/remotes/origin/b"), status: status(changes: 1)).isEmpty)
    }
}

@Suite struct OperationTests {
    @Test func buildsArguments() {
        #expect(GitOperation.checkout("b").arguments == ["switch", "b"])
        #expect(GitOperation.checkoutRemote("origin/b").arguments == ["switch", "--track", "origin/b"])
        #expect(GitOperation.create(name: "n", from: "main", checkout: true).arguments == ["switch", "--no-track", "-c", "n", "main"])
        #expect(GitOperation.create(name: "n", from: "abc123", checkout: false).arguments
            == ["branch", "--no-track", "--end-of-options", "n", "abc123"])
        #expect(GitOperation.rename(from: "a", to: "b").arguments == ["branch", "-m", "--end-of-options", "a", "b"])
        #expect(GitOperation.delete("b", force: false).arguments == ["branch", "-d", "b"])
        #expect(GitOperation.delete("b", force: true).arguments == ["branch", "-D", "b"])
        #expect(GitOperation.deleteRemote(remote: "origin", branch: "b").arguments == ["push", "origin", "--delete", "b"])
        #expect(GitOperation.setUpstream(branch: "b", upstream: "origin/b").arguments == ["branch", "--set-upstream-to=origin/b", "b"])
        #expect(GitOperation.fetch.arguments == ["fetch", "--all", "--prune"])
        #expect(GitOperation.pull.arguments == ["pull"])
        #expect(GitOperation.fastForward(local: "b", upstreamRef: "refs/remotes/origin/b").arguments
            == ["fetch", ".", "refs/remotes/origin/b:refs/heads/b"])
        #expect(GitOperation.fastForwardHead(upstream: "origin/b").arguments == ["merge", "--ff-only", "origin/b"])
        #expect(GitOperation.push(refspec: "b", remote: "origin", setUpstream: true, force: false).arguments
            == ["push", "--set-upstream", "origin", "b"])
        #expect(GitOperation.push(refspec: "b:c", remote: "fork", setUpstream: false, force: true).arguments
            == ["push", "--force-with-lease", "fork", "b:c"])
        #expect(GitOperation.push(refspec: "b:c", remote: "fork", setUpstream: false, force: true, expected: "abc").arguments
            == ["push", "--force-with-lease=refs/heads/c:abc", "fork", "b:c"])
        #expect(GitOperation.push(refspec: "b", remote: "origin", setUpstream: false, force: true, expected: "abc").arguments
            == ["push", "--force-with-lease=refs/heads/b:abc", "origin", "b"])
        #expect(GitOperation.merge("b").arguments == ["merge", "--no-edit", "b"])
        #expect(GitOperation.abortCherryPick.arguments == ["cherry-pick", "--abort"])
        #expect(GitOperation.continueCherryPick.arguments == ["cherry-pick", "--continue"])
        #expect(GitOperation.abortRevert.arguments == ["revert", "--abort"])
        #expect(GitOperation.continueRevert.arguments == ["revert", "--continue"])
        #expect(GitOperation.rebase(onto: "main").arguments == ["rebase", "main"])
        #expect(GitOperation.abortMerge.arguments == ["merge", "--abort"])
        #expect(GitOperation.abortRebase.arguments == ["rebase", "--abort"])
        #expect(GitOperation.continueMerge.arguments == ["merge", "--continue"])
        #expect(GitOperation.continueRebase.arguments == ["rebase", "--continue"])
    }

    @Test func forcePushNeverUsesPlainForce() {
        let arguments = GitOperation.push(refspec: "b", remote: "origin", setUpstream: false, force: true).arguments
        #expect(!arguments.contains("--force"))
        #expect(!arguments.contains("-f"))
    }

    @Test func knowsWhichOperationsUseTheNetwork() {
        #expect(GitOperation.fetch.usesNetwork)
        #expect(GitOperation.pull.usesNetwork)
        #expect(GitOperation.deleteRemote(remote: "o", branch: "b").usesNetwork)
        #expect(!GitOperation.fastForward(local: "b", upstreamRef: "r").usesNetwork)
        #expect(!GitOperation.merge("b").usesNetwork)
    }

    @Test func inProgressMapsToItsCommands() {
        #expect(InProgress.merge.abort == .abortMerge)
        #expect(InProgress.merge.proceed == .continueMerge)
        #expect(InProgress.rebase.abort == .abortRebase)
        #expect(InProgress.rebase.proceed == .continueRebase)
        #expect(InProgress.cherryPick.abort == .abortCherryPick)
        #expect(InProgress.revert.proceed == .continueRevert)
    }
}

@Suite struct TemplateTests {
    @Test func replacesPlaceholdersWithVariablesHoldingTheValues() {
        let rendered = Template.render("tool -s {PROFILE} {A}{PROFILE}", values: ["PROFILE": "home", "A": "x y"])
        #expect(rendered.command == "tool -s \"${RAMAL_VALUE_0}\" \"${RAMAL_VALUE_1}\"\"${RAMAL_VALUE_0}\"")
        #expect(rendered.environment == ["RAMAL_VALUE_0": "home", "RAMAL_VALUE_1": "x y"])
    }

    @Test func leavesUnknownKeysAndStrayBraces() {
        #expect(Template.render("echo {NOPE} {", values: ["A": "1"]).command == "echo {NOPE} {")
        #expect(Template.render("awk '{print}' {A}", values: ["A": "1"]).command == "awk '{print}' \"${RAMAL_VALUE_0}\"")
        #expect(Template.render("", values: [:]) == Template.Rendered(command: "", environment: [:]))
    }

    @Test func valuesNeverBecomePartOfTheCommandText() {
        let rendered = Template.render("echo \"{A}\" {A}", values: ["A": "$(rm -rf /); `x` \" '"])
        #expect(!rendered.command.contains("rm"))
        #expect(!rendered.command.contains("`"))
    }
}

@Suite struct FuzzyTests {
    @Test func matchesSubsequencesCaseInsensitively() {
        #expect(Fuzzy.score("gym", in: "home/GymPlan") != nil)
        #expect(Fuzzy.score("hgp", in: "home/gymplan") != nil)
        #expect(Fuzzy.score("xyz", in: "home/gymplan") == nil)
        #expect(Fuzzy.score("gymplanx", in: "gymplan") == nil)
        #expect(Fuzzy.score("", in: "anything") == 0)
    }

    @Test func agreesWithFirstMatchOnNonMatchesAndShortInputs() {
        #expect(Fuzzy.score("ab", in: "ba") == nil)
        #expect(Fuzzy.score("a", in: "a") != nil)
        #expect(Fuzzy.score("aa", in: "a") == nil)
        #expect(Fuzzy.score("aa", in: "aba") != nil)
    }

    @Test func ranksTighterAndShorterMatchesHigher() throws {
        let short = try #require(Fuzzy.score("gym", in: "home/gymplan"))
        let long = try #require(Fuzzy.score("gym", in: "labs/poc-gymplan"))
        let scattered = try #require(Fuzzy.score("gym", in: "big/yellow-map"))
        #expect(short > long)
        #expect(long > scattered)
    }
}
