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
        #expect(GitOperation.stage(paths: ["a b.txt", "c"]).arguments == ["add", "--", "a b.txt", "c"])
        #expect(GitOperation.stageAll.arguments == ["add", "--all"])
        #expect(GitOperation.unstage(paths: ["a"], hasHead: true).arguments == ["restore", "--staged", "--", "a"])
        #expect(GitOperation.unstage(paths: ["a"], hasHead: false).arguments == ["rm", "--cached", "-r", "--quiet", "--", "a"])
        #expect(GitOperation.discard(paths: ["a"]).arguments == ["restore", "--worktree", "--", "a"])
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

    @Test func stageAllTakesUntrackedAndDeleted() async throws {
        let box = try await Sandbox()
        try await box.commit("base", file: "gone.txt")
        try FileManager.default.removeItem(at: box.work.appendingPathComponent("gone.txt"))
        try box.write("new\n", to: "new.txt")
        try await box.repo.run(.stageAll)
        let files = try await box.repo.changes()
        #expect(files.map(\.staged) == [.deleted, .added])
        #expect(files.allSatisfy { $0.unstaged == nil })
    }
}
