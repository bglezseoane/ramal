import Testing
@testable import RamalCore

@Suite struct FreshnessTests {
    @Test func aReadThatStartedEarlierCannotReplaceANewerOne() {
        var freshness = Freshness<String>()
        let scan = freshness.begin()
        let refresh = freshness.begin()
        let newer = freshness.accept("a", readAt: refresh)
        let older = freshness.accept("a", readAt: scan)
        #expect(newer)
        #expect(!older)
    }

    @Test func readsInOrderAreAllAccepted() {
        var freshness = Freshness<String>()
        let first = freshness.accept("a", readAt: freshness.begin())
        let second = freshness.accept("a", readAt: freshness.begin())
        #expect(first && second)
    }

    @Test func keysAreIndependent() {
        var freshness = Freshness<String>()
        let early = freshness.begin()
        let late = freshness.begin()
        let a = freshness.accept("a", readAt: late)
        let b = freshness.accept("b", readAt: early)
        #expect(a && b)
    }
}
