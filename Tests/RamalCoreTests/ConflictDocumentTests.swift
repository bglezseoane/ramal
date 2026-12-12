import Testing
@testable import RamalCore

@Suite struct ConflictDocumentTests {
    static let twoBlocks = """
        one
        two
        three
        four
        <<<<<<< HEAD
        ours a
        =======
        theirs a
        theirs a2
        >>>>>>> feature
        middle
        <<<<<<< HEAD
        =======
        theirs b
        >>>>>>> feature
        end

        """

    @Test func readsBlocksWithLabelsLinesAndContext() {
        let document = ConflictDocument.parse(Self.twoBlocks)
        #expect(document.blocks.count == 2)
        let first = document.blocks[0]
        #expect(first.oursLabel == "HEAD")
        #expect(first.theirsLabel == "feature")
        #expect(first.ours == ["ours a"])
        #expect(first.theirs == ["theirs a", "theirs a2"])
        #expect(first.startLine == 5)
        #expect(first.before == ["two", "three", "four"])
        #expect(first.after == ["middle"])
        let second = document.blocks[1]
        #expect(second.ours.isEmpty)
        #expect(second.theirs == ["theirs b"])
        #expect(second.startLine == 12)
        #expect(second.before == ["middle"])
        #expect(second.after == ["end"])
    }

    @Test func buildsTheTextFromOneChoicePerBlock() {
        let document = ConflictDocument.parse(Self.twoBlocks)
        #expect(document.resolved([.ours, .theirs]) == "one\ntwo\nthree\nfour\nours a\nmiddle\ntheirs b\nend\n")
        #expect(document.resolved([.both, .ours]) == "one\ntwo\nthree\nfour\nours a\ntheirs a\ntheirs a2\nmiddle\nend\n")
        #expect(document.resolved([.ours]) == nil)
        #expect(document.resolved([.ours, .ours, .ours]) == nil)
    }

    @Test func dropsTheCommonAncestorOfDiff3Style() {
        let text = "<<<<<<< HEAD\nours\n||||||| 1234abc\nbase\n=======\ntheirs\n>>>>>>> other\n"
        let document = ConflictDocument.parse(text)
        #expect(document.blocks.count == 1)
        #expect(document.blocks[0].ours == ["ours"])
        #expect(document.blocks[0].theirs == ["theirs"])
        #expect(document.resolved([.both]) == "ours\ntheirs\n")
    }

    @Test func keepsWindowsLineEndings() {
        let text = "a\r\n<<<<<<< HEAD\r\nours\r\n=======\r\ntheirs\r\n>>>>>>> other\r\nz\r\n"
        let document = ConflictDocument.parse(text)
        #expect(document.blocks.count == 1)
        #expect(document.blocks[0].theirsLabel == "other")
        #expect(document.resolved([.both]) == "a\r\nours\r\ntheirs\r\nz\r\n")
    }

    @Test func keepsAMissingFinalNewline() {
        let text = "<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> other\nlast"
        #expect(ConflictDocument.parse(text).resolved([.theirs]) == "theirs\nlast")
        #expect(ConflictDocument.parse(text).blocks[0].after == ["last"])
    }

    @Test(arguments: [
        "Title\n=======\ntext\n",
        "<<<<<<< HEAD\nnever closed\n=======\nstill open\n",
        ">>>>>>> stray\n",
        "<<<<<<< HEAD\nours\n>>>>>>> no separator\n",
        "<<<<<<<x\nours\n=======\ntheirs\n>>>>>>>x\n",
        "",
    ])
    func textWithoutAWellFormedBlockIsLeftAlone(text: String) {
        let document = ConflictDocument.parse(text)
        #expect(document.blocks.isEmpty)
        #expect(document.resolved([]) == text)
    }

    @Test func aBlockAfterAnUnfinishedOneIsStillRead() {
        let text = "<<<<<<< HEAD\nlost\n<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> other\n"
        let document = ConflictDocument.parse(text)
        #expect(document.blocks.count == 1)
        #expect(document.blocks[0].startLine == 3)
        #expect(document.resolved([.ours]) == "<<<<<<< HEAD\nlost\nours\n")
    }

    @Test func aSeparatorLineInsideTheSecondSideIsContent() {
        let text = "<<<<<<< HEAD\nours\n=======\nTitle\n=======\n>>>>>>> other\n"
        #expect(ConflictDocument.parse(text).blocks[0].theirs == ["Title", "======="])
    }
}
