import Foundation
import Testing
@testable import RamalCore

extension Sandbox {
    func commitCount() async throws -> String {
        try await Git.run(["rev-list", "--count", "HEAD"], in: work).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@Suite struct CommitOperationTests {
    @Test func argumentsOfTheNewOperations() {
        #expect(GitOperation.stage(paths: ["a b.txt", "c"]).arguments == ["add", "--", ":(literal)a b.txt", ":(literal)c"])
        #expect(GitOperation.unstage(paths: ["a"], hasHead: true).arguments == ["restore", "--staged", "--", ":(literal)a"])
        #expect(GitOperation.unstage(paths: ["a"], hasHead: false).arguments
            == ["rm", "--cached", "-r", "-f", "--quiet", "--", ":(literal)a"])
        #expect(GitOperation.discard(paths: ["a"]).arguments == ["restore", "--worktree", "--", ":(literal)a"])
        #expect(GitOperation.commit(message: "-x", amend: false).arguments == ["commit", "--message=-x"])
        #expect(GitOperation.commit(message: "m", amend: true).arguments == ["commit", "--amend", "--message=m"])
    }
}

@Suite struct CommitRepositoryTests {
    @Test func commitsWhatIsStagedWithTheMessageAsTyped() async throws {
        let box = try await Sandbox()
        try await box.commit("base", file: "one.txt", content: "one\n")
        try box.write("one\nmore\n", to: "one.txt")
        try box.write("two\n", to: "two.txt")
        try await box.repo.run(.stage(paths: ["one.txt"]))
        let message = "Title\n\n# not a comment\n\nSecond paragraph"
        try await box.repo.run(.commit(message: message, amend: false))
        #expect(try await box.repo.message(of: "HEAD") == message)
        let files = try await box.repo.changes()
        #expect(files.map(\.path) == ["two.txt"])
        #expect(files[0].staged == nil && files[0].unstaged == .untracked)
    }

    @Test func amendReplacesTheLastCommit() async throws {
        let box = try await Sandbox()
        try await box.commit("base")
        try await box.commit("second", file: "other.txt")
        try await box.repo.run(.commit(message: "Reworded", amend: true))
        #expect(try await box.commitCount() == "2")
        #expect(try await box.repo.message(of: "HEAD") == "Reworded")
    }

    @Test func aRefusingHookKeepsEverything() async throws {
        let box = try await Sandbox()
        try await box.commit("base")
        // A global `core.hooksPath` would leave the repository's own hooks out.
        try await Git.run(["config", "core.hooksPath", ".git/hooks"], in: box.work)
        let hook = box.work.appendingPathComponent(".git/hooks/pre-commit")
        try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho 'no way' >&2\nexit 1\n".utf8).write(to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        try box.write("changed\n", to: "file.txt")
        try await box.repo.run(.stage(paths: ["file.txt"]))

        await #expect { try await box.repo.run(.commit(message: "refused", amend: false)) } throws: { error in
            error.localizedDescription.contains("no way")
        }
        #expect(try await box.commitCount() == "1")
        let file = try #require(try await box.repo.changes().first)
        #expect(file.staged == .modified && file.unstaged == nil)
    }

    @Test func unstagesWithAndWithoutAFirstCommit() async throws {
        let box = try await Sandbox()
        try box.write("first\n", to: "file.txt")
        try await box.repo.run(.stage(paths: ["file.txt"]))
        #expect(await box.repo.hasHead() == false)
        try await box.repo.run(.unstage(paths: ["file.txt"], hasHead: false))
        var file = try #require(try await box.repo.changes().first)
        #expect(file.staged == nil && file.unstaged == .untracked)
        #expect(try box.read("file.txt") == "first\n")

        try await box.commit("base", file: "file.txt", content: "first\n")
        try box.write("second\n", to: "file.txt")
        try await box.repo.run(.stage(paths: ["file.txt"]))
        #expect(await box.repo.hasHead())
        try await box.repo.run(.unstage(paths: ["file.txt"], hasHead: true))
        file = try #require(try await box.repo.changes().first)
        #expect(file.staged == nil && file.unstaged == .modified)
    }

    @Test func unstagingARenameTakesBothPaths() async throws {
        let box = try await Sandbox()
        try await box.commit("base", file: "old.txt", content: "same\ncontent\nhere\n")
        try await Git.run(["mv", "old.txt", "new.txt"], in: box.work)
        try await box.repo.run(.unstage(paths: ["old.txt", "new.txt"], hasHead: true))
        let files = try await box.repo.changes()
        #expect(files.map(\.path) == ["old.txt", "new.txt"])
        #expect(files.map(\.unstaged) == [.deleted, .untracked])
        #expect(files.allSatisfy { $0.staged == nil })
    }

    @Test func discardKeepsTheStagedPart() async throws {
        let box = try await Sandbox()
        try await box.commit("base", file: "file.txt", content: "one\n")
        try box.write("one\nstaged\n", to: "file.txt")
        try await box.repo.run(.stage(paths: ["file.txt"]))
        try box.write("one\nstaged\nunstaged\n", to: "file.txt")
        try await box.repo.run(.discard(paths: ["file.txt"]))
        #expect(try box.read("file.txt") == "one\nstaged\n")
        let file = try #require(try await box.repo.changes().first)
        #expect(file.staged == .modified && file.unstaged == nil)
    }

    @Test func stagingTakesUntrackedAndDeleted() async throws {
        let box = try await Sandbox()
        try await box.commit("base", file: "gone.txt")
        try FileManager.default.removeItem(at: box.work.appendingPathComponent("gone.txt"))
        try box.write("new\n", to: "new.txt")
        try await box.repo.run(.stage(paths: ["gone.txt", "new.txt"]))
        let files = try await box.repo.changes()
        #expect(files.map(\.staged) == [.deleted, .added])
        #expect(files.allSatisfy { $0.unstaged == nil })
    }

    /// Git reads a pathspec as a pattern: `[ab].txt` would also be `a.txt`.
    @Test func namesAreNotReadAsPatterns() async throws {
        let box = try await Sandbox()
        try box.write("a\n", to: "a.txt")
        try box.write("x\n", to: "x.txt")
        try box.write("pattern\n", to: "[ab].txt")
        try box.write("magic\n", to: ":!x.txt")
        try await Git.run(["add", "--all"], in: box.work)
        try await Git.run(["commit", "-m", "base"], in: box.work)
        for file in ["a.txt", "x.txt", "[ab].txt", ":!x.txt"] { try box.write("changed\n", to: file) }

        try await box.repo.run(.discard(paths: ["[ab].txt", ":!x.txt"]))
        #expect(try box.read("[ab].txt") == "pattern\n")
        #expect(try box.read(":!x.txt") == "magic\n")
        #expect(try box.read("a.txt") == "changed\n")
        #expect(try box.read("x.txt") == "changed\n")

        try box.write("changed\n", to: "[ab].txt")
        try await box.repo.run(.stage(paths: ["[ab].txt"]))
        var files = try await box.repo.changes()
        #expect(files.filter { $0.staged != nil }.map(\.path) == ["[ab].txt"])
        try await box.repo.run(.stage(paths: ["a.txt"]))
        try await box.repo.run(.unstage(paths: ["[ab].txt"], hasHead: true))
        files = try await box.repo.changes()
        #expect(files.filter { $0.staged != nil }.map(\.path) == ["a.txt"])
    }

    @Test func unstagesAFileEditedAfterStagingBeforeTheFirstCommit() async throws {
        let box = try await Sandbox()
        try box.write("first\n", to: "file.txt")
        try await box.repo.run(.stage(paths: ["file.txt"]))
        try box.write("first\nsecond\n", to: "file.txt")
        try await box.repo.run(.unstage(paths: ["file.txt"], hasHead: false))
        let file = try #require(try await box.repo.changes().first)
        #expect(file.staged == nil && file.unstaged == .untracked)
        #expect(try box.read("file.txt") == "first\nsecond\n")
    }

    /// `git add -N`: git knows the path but holds none of its content, so
    /// restoring it from the index would empty the file.
    @Test func aFileMeantToBeAddedIsForgottenNotEmptied() async throws {
        let box = try await Sandbox()
        try await box.commit("base")
        try box.write("precious\n", to: "new.txt")
        try await Git.run(["add", "-N", "new.txt"], in: box.work)
        var file = try #require(try await box.repo.changes().first)
        #expect(file.staged == nil && file.unstaged == .added)
        #expect(file.hasNoCopyInGit)
        try await box.repo.run(.unstage(paths: ["new.txt"], hasHead: false))
        file = try #require(try await box.repo.changes().first)
        #expect(file.unstaged == .untracked && file.hasNoCopyInGit)
        #expect(try box.read("new.txt") == "precious\n")
    }

    @Test func aChangedFileHasACopyInGit() {
        let files = Changes.parse("1 .M N... 100644 100644 100644 a b edited.txt\01 AM N... 000000 100644 100644 a b new.txt\0")
        #expect(files.map(\.hasNoCopyInGit) == [false, false])
    }

    @Test func patchNamesSurviveTheUsersDiffSettings() async throws {
        let box = try await Sandbox()
        try await box.commit("base", file: "one.txt", content: "one\n")
        try await Git.run(["config", "diff.noprefix", "true"], in: box.work)
        try box.write("one\nmore\n", to: "one.txt")
        let file = try #require(try await box.repo.changes().first)
        #expect(await box.repo.diff(of: file, staged: false).contains("+++ b/one.txt"))
        try await Git.run(["commit", "-am", "more"], in: box.work)
        #expect(PatchFiles.parse(try await box.repo.show("HEAD")).map(\.path) == ["one.txt"])
    }
}
