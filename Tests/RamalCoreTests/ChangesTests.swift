import Foundation
import Testing
@testable import RamalCore

extension Sandbox {
    func write(_ content: String, to file: String) throws {
        let url = work.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
    }
}

@Suite struct ChangesParserTests {
    @Test func readsEveryKindOfChangeAndSkipsConflicts() {
        let output = [
            "1 .M N... 100644 100644 100644 a b edited.txt",
            "1 M. N... 100644 100644 100644 a b staged.txt",
            "1 MM N... 100644 100644 100644 a b both.txt",
            "1 A. N... 000000 100644 100644 a b new.txt",
            "1 .D N... 100644 100644 000000 a b gone.txt",
            "1 MD N... 100644 100644 000000 a b staged then gone.txt",
            "1 .T N... 100644 100644 120000 a b link",
            "2 R. N... 100644 100644 100644 a b R100 dir/new name ñ.txt",
            "old name.txt",
            "u UU N... 100644 100644 100644 100644 a b c conflict.txt",
            "? untracked.txt",
            "? folder/",
            "",
        ].joined(separator: "\0")
        let files = Changes.parse(output)
        #expect(files.map(\.path) == [
            "edited.txt", "staged.txt", "both.txt", "new.txt", "gone.txt", "staged then gone.txt", "link",
            "dir/new name ñ.txt", "untracked.txt", "folder/",
        ])
        #expect(files.map(\.staged) == [nil, .modified, .modified, .added, nil, .modified, nil, .renamed, nil, nil])
        #expect(files.map(\.unstaged) == [
            .modified, nil, .modified, nil, .deleted, .deleted, .typeChanged, nil, .untracked, .untracked,
        ])
        #expect(files[7].originalPath == "old name.txt")
        #expect(files[0].originalPath == nil)
    }

    @Test func titlesSayWhatHappenedToTheFile() {
        let files = Changes.parse("2 R. N... 100644 100644 100644 a b R100 new.txt\0old.txt\0? other.txt\0")
        #expect(files[0].title(of: .renamed) == "renamed from old.txt")
        #expect(files[1].title(of: .untracked) == "untracked")
    }

    @Test func untrackedTextIsShownAsAddedLines() {
        #expect(Changes.patch(ofNew: "one\ntwo\n") == "+one\n+two\n")
        #expect(Changes.patch(ofNew: "no newline") == "+no newline\n")
        #expect(Changes.patch(ofNew: "") == "")
    }
}

@Suite struct ChangesRepositoryTests {
    @Test func listsWhatIsNotCommitted() async throws {
        let box = try await Sandbox()
        try await box.commit("base", file: "file.txt", content: "base\n")
        try box.write("changed\n", to: "file.txt")
        try box.write("new\n", to: "new file.txt")
        let files = try await box.repo.changes()
        #expect(files.map(\.path) == ["file.txt", "new file.txt"])
        #expect(files.map(\.unstaged) == [.modified, .untracked])
    }

    @Test func cleanRepoHasNoChanges() async throws {
        let box = try await Sandbox()
        try await box.commit("base")
        #expect(try await box.repo.changes().isEmpty)
    }

    @Test func diffSplitsStagedFromUnstaged() async throws {
        let box = try await Sandbox()
        try await box.commit("base", file: "file.txt", content: "one\ntwo\n")
        try box.write("one\ntwo\nstaged\n", to: "file.txt")
        try await box.repo.run(.stage(paths: ["file.txt"]))
        try box.write("one\ntwo\nstaged\nunstaged\n", to: "file.txt")
        let file = try #require(try await box.repo.changes().first)
        #expect(file.staged == .modified && file.unstaged == .modified)
        let staged = await box.repo.diff(of: file, staged: true)
        #expect(staged.contains("+staged") && !staged.contains("+unstaged"))
        let unstaged = await box.repo.diff(of: file, staged: false)
        #expect(unstaged.contains("+unstaged") && !unstaged.contains("+staged"))
    }

    @Test func diffOfAnUntrackedFileIsItsContent() async throws {
        let box = try await Sandbox()
        try await box.commit("base")
        try box.write("hello\n", to: "new.txt")
        let file = try #require(try await box.repo.changes().first)
        #expect(await box.repo.diff(of: file, staged: false) == "+hello\n")
    }

    @Test func diffExplainsWhatItCannotShow() async throws {
        let box = try await Sandbox()
        try await box.commit("base")
        try box.write("x\n", to: "folder/inside.txt")
        try Data([0xFF, 0xFE, 0x00]).write(to: box.work.appendingPathComponent("blob.bin"))
        let files = try await box.repo.changes()
        #expect(files.map(\.path) == ["blob.bin", "folder/"])
        #expect(await box.repo.diff(of: files[0], staged: false) == "A binary or very large file: its content is not shown.")
        #expect(await box.repo.diff(of: files[1], staged: false) == "An untracked folder.")
    }

    @Test func diffWorksBeforeTheFirstCommit() async throws {
        let box = try await Sandbox()
        try box.write("first\n", to: "file.txt")
        try await box.repo.run(.stage(paths: ["file.txt"]))
        let file = try #require(try await box.repo.changes().first)
        #expect(file.staged == .added)
        #expect(await box.repo.diff(of: file, staged: true).contains("+first"))
    }

    @Test func diffOfARenameShowsBothNames() async throws {
        let box = try await Sandbox()
        try await box.commit("base", file: "old.txt", content: "same\ncontent\nhere\n")
        try await Git.run(["mv", "old.txt", "new.txt"], in: box.work)
        let file = try #require(try await box.repo.changes().first)
        #expect(file.staged == .renamed)
        let diff = await box.repo.diff(of: file, staged: true)
        #expect(diff.contains("rename from old.txt") && diff.contains("rename to new.txt"))
    }
}
