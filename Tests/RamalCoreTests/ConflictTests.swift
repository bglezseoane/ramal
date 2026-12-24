import Foundation
import Testing
@testable import RamalCore

extension Sandbox {
    /// Leaves a merge of `other` into `main` stopped on `file`. A nil side
    /// deletes the file there.
    func conflict(file: String = "file.txt", ours: String? = "ours\n", theirs: String? = "theirs\n") async throws {
        try await commit("base", file: file, content: "base\n")
        try await repo.run(.create(name: "other", from: "main", checkout: true))
        try await change(file, to: theirs, message: "theirs")
        try await repo.run(.checkout("main"))
        try await change(file, to: ours, message: "ours")
        _ = try? await repo.run(.merge("refs/heads/other"))
    }

    private func change(_ file: String, to content: String?, message: String) async throws {
        if let content {
            try await commit(message, file: file, content: content)
        } else {
            try await Git.run(["rm", "--quiet", "--", file], in: work)
            try await Git.run(["commit", "-m", message], in: work)
        }
    }

    func read(_ file: String) throws -> String {
        try String(contentsOf: work.appendingPathComponent(file), encoding: .utf8)
    }

    func exists(_ file: String) -> Bool {
        FileManager.default.fileExists(atPath: work.appendingPathComponent(file).path)
    }
}

@Suite struct ConflictParserTests {
    @Test func statusCountsConflictsApartFromOtherChanges() {
        let output = """
            # branch.head main
            1 .M N... 100644 100644 100644 aaa bbb file.txt
            u UU N... 100644 100644 100644 100644 aaa bbb ccc conflict.txt
            ? untracked.txt
            """
        let status = RepoStatus.parse(output)
        #expect(status.conflicts == 1)
        #expect(status.changes == 3)
    }

    @Test func readsUnmergedRecordsAndSkipsTheRest() {
        let zeros = String(repeating: "0", count: 40)
        let output = [
            "1 .M N... 100644 100644 100644 a b x.txt",
            "2 R. N... 100644 100644 100644 a b R100 new.txt",
            "u old.txt",
            "u UU N... 100644 100644 100644 100644 a b c dir/with space ñ.txt",
            "u UD N... 100644 100644 000000 100644 a b \(zeros) gone.txt",
            "u AA N... 000000 120000 120000 120000 \(zeros) b c link",
            "? u",
            "",
        ].joined(separator: "\0")
        let files = Conflicts.parse(output)
        #expect(files.map(\.path) == ["dir/with space ñ.txt", "gone.txt", "link"])
        #expect(files[0].kind == .bothModified)
        #expect(files[0].has(.ours) && files[0].has(.theirs) && files[0].isRegularFile)
        #expect(files[1].kind == .deletedByThem)
        #expect(files[1].has(.ours) && !files[1].has(.theirs))
        #expect(files[2].kind == .bothAdded)
        #expect(!files[2].isRegularFile)
    }

    @Test func resolutionTakesASideOrRemovesTheFile() {
        let zeros = String(repeating: "0", count: 40)
        let file = Conflicts.parse("u UD N... 100644 100644 000000 100644 a b \(zeros) -odd name.txt\0")[0]
        #expect(file.resolution(taking: .ours).map(\.arguments)
            == [["checkout", "--ours", "--", ":(literal)-odd name.txt"], ["add", "--", ":(literal)-odd name.txt"]])
        #expect(file.resolution(taking: .theirs).map(\.arguments) == [["rm", "--quiet", "--", ":(literal)-odd name.txt"]])
        #expect(GitOperation.restoreConflict(path: "a b").arguments == ["checkout", "--merge", "--", ":(literal)a b"])
    }

    @Test func sidesAreNamedByWhatTheyAre() {
        #expect(ConflictSide.ours.title(during: .merge) == "Current branch")
        #expect(ConflictSide.theirs.title(during: .merge) == "Being merged")
        #expect(ConflictSide.theirs.title(during: nil) == "Being merged")
        #expect(ConflictSide.ours.title(during: .rebase) == "Already applied")
        #expect(ConflictSide.theirs.title(during: .cherryPick) == "Being applied")
    }
}

@Suite struct ConflictResolutionTests {
    @Test func mergeConflictListsTheFile() async throws {
        let box = try await Sandbox()
        try await box.conflict()
        #expect(try await box.repo.status().conflicts == 1)
        let files = try await box.repo.conflicts()
        #expect(files.map(\.path) == ["file.txt"])
        #expect(files.first?.kind == .bothModified)
    }

    @Test func cleanRepoHasNoConflicts() async throws {
        let box = try await Sandbox()
        try await box.seed()
        #expect(try await box.repo.status().conflicts == 0)
        #expect(try await box.repo.conflicts().isEmpty)
    }

    @Test(arguments: [(ConflictSide.ours, "ours\n"), (ConflictSide.theirs, "theirs\n")])
    func takingASideResolvesTheFileAndLetsTheMergeContinue(side: ConflictSide, expected: String) async throws {
        let box = try await Sandbox()
        try await box.conflict(file: "with space ñ.txt")
        let file = try #require(try await box.repo.conflicts().first)
        #expect(file.path == "with space ñ.txt")
        for operation in file.resolution(taking: side) { try await box.repo.run(operation) }
        #expect(try box.read("with space ñ.txt") == expected)
        #expect(try await box.repo.conflicts().isEmpty)
        try await box.repo.run(.continueMerge)
        #expect(await box.repo.inProgress() == nil)
    }

    @Test func fileDeletedOnTheOtherSideCanBeKeptOrRemoved() async throws {
        var box = try await Sandbox()
        try await box.conflict(theirs: nil)
        var file = try #require(try await box.repo.conflicts().first)
        #expect(file.kind == .deletedByThem)
        for operation in file.resolution(taking: .theirs) { try await box.repo.run(operation) }
        #expect(!box.exists("file.txt"))
        #expect(try await box.repo.conflicts().isEmpty)
        try await box.repo.run(.continueMerge)

        box = try await Sandbox()
        try await box.conflict(theirs: nil)
        file = try #require(try await box.repo.conflicts().first)
        for operation in file.resolution(taking: .ours) { try await box.repo.run(operation) }
        #expect(try box.read("file.txt") == "ours\n")
        try await box.repo.run(.continueMerge)
        #expect(await box.repo.inProgress() == nil)
    }

    @Test func fileDeletedOnThisSideCanBeTakenOrRemoved() async throws {
        var box = try await Sandbox()
        try await box.conflict(ours: nil)
        var file = try #require(try await box.repo.conflicts().first)
        #expect(file.kind == .deletedByUs)
        for operation in file.resolution(taking: .ours) { try await box.repo.run(operation) }
        #expect(!box.exists("file.txt"))
        try await box.repo.run(.continueMerge)

        box = try await Sandbox()
        try await box.conflict(ours: nil)
        file = try #require(try await box.repo.conflicts().first)
        for operation in file.resolution(taking: .theirs) { try await box.repo.run(operation) }
        #expect(try box.read("file.txt") == "theirs\n")
        try await box.repo.run(.continueMerge)
        #expect(await box.repo.inProgress() == nil)
    }

    @Test func blocksAreResolvedWrittenAndStaged() async throws {
        let box = try await Sandbox()
        try await box.conflict()
        let file = try #require(try await box.repo.conflicts().first)
        let text = try #require(box.repo.conflictText(of: file))
        let document = ConflictDocument.parse(text)
        #expect(document.blocks.count == 1)
        #expect(document.blocks[0].ours == ["ours"])
        #expect(document.blocks[0].theirs == ["theirs"])
        #expect(document.blocks[0].theirsLabel == "refs/heads/other")

        let resolved = try #require(document.resolved([.both]))
        try box.repo.writeResolved(resolved, to: file.path, replacing: text)
        try await box.repo.run(.stage(paths: [file.path]))
        #expect(try box.read("file.txt") == "ours\ntheirs\n")
        #expect(try await box.repo.conflicts().isEmpty)
        try await box.repo.run(.continueMerge)
        #expect(await box.repo.inProgress() == nil)
    }

    @Test func writingKeepsTheFileMode() async throws {
        let box = try await Sandbox()
        try await box.conflict()
        let url = box.work.appendingPathComponent("file.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        let text = try box.read("file.txt")
        try box.repo.writeResolved("done\n", to: "file.txt", replacing: text)
        #expect(try box.read("file.txt") == "done\n")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o755)
    }

    @Test func fileChangedSinceItWasReadIsNotOverwritten() async throws {
        let box = try await Sandbox()
        try await box.conflict()
        let text = try box.read("file.txt")
        try "edited elsewhere\n".write(to: box.work.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        #expect(throws: ConflictError.self) {
            try box.repo.writeResolved("done\n", to: "file.txt", replacing: text)
        }
        #expect(try box.read("file.txt") == "edited elsewhere\n")
    }

    @Test func resolvedFileCanBePutBackInConflict() async throws {
        let box = try await Sandbox()
        try await box.conflict()
        let file = try #require(try await box.repo.conflicts().first)
        for operation in file.resolution(taking: .ours) { try await box.repo.run(operation) }
        #expect(try await box.repo.conflicts().isEmpty)

        try await box.repo.run(.restoreConflict(path: "file.txt"))
        #expect(try await box.repo.conflicts().map(\.path) == ["file.txt"])
        #expect(ConflictDocument.parse(try box.read("file.txt")).blocks.count == 1)
    }

    @Test func rebaseConflictIsResolvedAndContinued() async throws {
        let box = try await Sandbox()
        try await box.conflict()
        try await box.repo.run(.abortMerge)
        try await box.repo.run(.checkout("other"))
        _ = try? await box.repo.run(.rebase(onto: "refs/heads/main"))
        #expect(await box.repo.inProgress() == .rebase)

        // In a rebase the commit being replayed is "theirs".
        let file = try #require(try await box.repo.conflicts().first)
        for operation in file.resolution(taking: .theirs) { try await box.repo.run(operation) }
        #expect(try box.read("file.txt") == "theirs\n")
        try await box.repo.run(.continueRebase)
        #expect(await box.repo.inProgress() == nil)
        #expect(try await box.repo.commits(of: "other", limit: 3).map(\.subject) == ["theirs", "ours", "base"])
    }

    @Test func textIsOnlyOfferedForRegularUTF8Files() async throws {
        let box = try await Sandbox()
        try await box.conflict()
        let file = try #require(try await box.repo.conflicts().first)
        #expect(box.repo.conflictText(of: file) != nil)
        try Data([0xFF, 0xFE, 0x00, 0xC3]).write(to: box.work.appendingPathComponent("file.txt"))
        #expect(box.repo.conflictText(of: file) == nil)
        let zeros = String(repeating: "0", count: 40)
        let link = Conflicts.parse("u AA N... 000000 120000 120000 120000 \(zeros) b c file.txt\0")[0]
        #expect(box.repo.conflictText(of: link) == nil)
    }
}
