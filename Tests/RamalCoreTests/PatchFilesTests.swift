import Foundation
import Testing
@testable import RamalCore

@Suite struct PatchFilesTests {
    @Test func splitsAtEachFile() {
        let patch = """
         a.txt | 2 +-
         b.txt | 1 +

        diff --git a/a.txt b/a.txt
        index 1111111..2222222 100644
        --- a/a.txt
        +++ b/a.txt
        @@ -1,2 +1,2 @@
         same
        -old
        +new
        diff --git a/b.txt b/b.txt
        index 3333333..4444444 100644
        --- a/b.txt
        +++ b/b.txt
        @@ -1 +1,2 @@
         same
        +more

        """
        let files = PatchFiles.parse(patch)
        #expect(files.map(\.path) == ["a.txt", "b.txt"])
        #expect(files.map(\.added) == [1, 1])
        #expect(files.map(\.removed) == [1, 0])
        #expect(files[0].text == "@@ -1,2 +1,2 @@\n same\n-old\n+new\n")
        #expect(files[1].text == "@@ -1 +1,2 @@\n same\n+more\n")
    }

    @Test func readsDeletionsRenamesAndBinaries() {
        let patch = """
        diff --git a/gone.txt b/gone.txt
        deleted file mode 100644
        index 1111111..0000000
        --- a/gone.txt
        +++ /dev/null
        @@ -1 +0,0 @@
        -bye
        diff --git a/old.txt b/new.txt
        similarity index 100%
        rename from old.txt
        rename to new.txt
        diff --git a/x.png b/x.png
        index 1111111..2222222 100644
        Binary files a/x.png and b/x.png differ
        diff --git a/run.sh b/run.sh
        old mode 100644
        new mode 100755

        """
        let files = PatchFiles.parse(patch)
        #expect(files.map(\.path) == ["gone.txt", "new.txt", "x.png", "run.sh"])
        #expect(files[0].removed == 1 && files[0].added == 0)
        #expect(files[1].text == "")
        #expect(files[2].text == "Binary files a/x.png and b/x.png differ\n")
        #expect(files[3].text == "")
    }

    @Test func pathsWithSpaces() {
        let patch = """
        diff --git a/dir/my file.txt b/dir/my file.txt
        index 1111111..2222222 100644
        --- a/dir/my file.txt\t
        +++ b/dir/my file.txt\t
        @@ -1 +1 @@
        -a
        +b
        diff --git a/my script.sh b/my script.sh
        old mode 100644
        new mode 100755

        """
        #expect(PatchFiles.parse(patch).map(\.path) == ["dir/my file.txt", "my script.sh"])
    }

    @Test func aLineThatLooksLikeAHeaderInsideAHunkIsContent() {
        let patch = """
        diff --git a/notes.md b/notes.md
        index 1111111..2222222 100644
        --- a/notes.md
        +++ b/notes.md
        @@ -1,2 +1,2 @@
        --- a rule
        +++ a heading

        """
        let files = PatchFiles.parse(patch)
        #expect(files.map(\.path) == ["notes.md"])
        #expect(files[0].added == 1 && files[0].removed == 1)
    }

    @Test func readsTheCombinedPatchOfAMerge() {
        let patch = """
        diff --cc file.txt
        index 1111111,2222222..3333333
        --- a/file.txt
        +++ b/file.txt
        @@@ -1,2 -1,2 +1,3 @@@
          base
         +ours
        + theirs
        diff --cc only name.txt
        index 1111111,2222222..3333333

        """
        let files = PatchFiles.parse(patch)
        #expect(files.map(\.path) == ["file.txt", "only name.txt"])
        #expect(files[0].text.hasPrefix("@@@ -1,2"))
    }

    @Test func emptyPatchHasNoFiles() {
        #expect(PatchFiles.parse("").isEmpty)
        #expect(PatchFiles.parse(" a.txt | 2 +-\n").isEmpty)
    }

    @Test func showOfACommitSplits() async throws {
        let box = try await Sandbox()
        try await box.commit("base", file: "one.txt", content: "one\n")
        try box.write("one\nmore\n", to: "one.txt")
        try box.write("two\n", to: "two.txt")
        try await Git.run(["add", "--all"], in: box.work)
        try await Git.run(["commit", "-m", "both"], in: box.work)
        let hash = try await Git.run(["rev-parse", "HEAD"], in: box.work).trimmingCharacters(in: .whitespacesAndNewlines)
        let files = PatchFiles.parse(try await box.repo.show(hash))
        #expect(files.map(\.path) == ["one.txt", "two.txt"])
        #expect(files.map(\.added) == [1, 1])
    }
}
