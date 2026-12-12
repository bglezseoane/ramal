import Foundation
import Testing
@testable import RamalCore

@Suite struct OpeningTests {
    let root = URL(fileURLWithPath: "/r")
    let repos = [
        CatalogRepo(path: "home/foo", url: nil),
        CatalogRepo(path: "home/foo/vendor/inner", url: nil),
        CatalogRepo(path: "work/bar.git", url: nil),
        CatalogRepo(path: "/elsewhere/opened", url: nil),
    ]

    @Test func matchesTheRepoAtTheFolderOrAboveIt() {
        #expect(Opening.match(URL(fileURLWithPath: "/r/home/foo"), root: root, in: repos) == "home/foo")
        #expect(Opening.match(URL(fileURLWithPath: "/r/home/foo/src/deep"), root: root, in: repos) == "home/foo")
        #expect(Opening.match(URL(fileURLWithPath: "/r/work/bar.git/"), root: root, in: repos) == "work/bar.git")
        #expect(Opening.match(URL(fileURLWithPath: "/elsewhere/opened/src"), root: root, in: repos) == "/elsewhere/opened")
    }

    @Test func prefersTheDeepestRepo() {
        #expect(Opening.match(URL(fileURLWithPath: "/r/home/foo/vendor/inner/x"), root: root, in: repos) == "home/foo/vendor/inner")
    }

    @Test func doesNotMatchAGroupASiblingOrAnotherTree() {
        #expect(Opening.match(URL(fileURLWithPath: "/r/home"), root: root, in: repos) == nil)
        #expect(Opening.match(URL(fileURLWithPath: "/r/home/foobar"), root: root, in: repos) == nil)
        #expect(Opening.match(URL(fileURLWithPath: "/other/home/foo"), root: root, in: repos) == nil)
        #expect(Opening.match(URL(fileURLWithPath: "/r/home/foo"), root: nil, in: repos) == nil)
    }

    @Test func seesThroughASymlinkedRoot() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ramal-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let real = base.appendingPathComponent("real/home/foo/src")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = base.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: base.appendingPathComponent("real"))
        // The catalog root is the link; the shell reports the real folder.
        #expect(Opening.match(real, root: link, in: repos) == "home/foo")
        #expect(Opening.match(link.appendingPathComponent("home/foo"), root: base.appendingPathComponent("real"), in: repos) == "home/foo")
    }

    @Test func openedReposAreAbsoluteAndHaveNoGroup() {
        let opened = CatalogRepo(path: "/Users/me/code/thing.git", url: nil)
        #expect(opened.isOpened)
        #expect(opened.name == "thing")
        #expect(opened.group == "")
        #expect(opened.topGroup == "")
        #expect(opened.location(root: URL(fileURLWithPath: "/r"))?.path == "/Users/me/code/thing.git")
        #expect(opened.location(root: nil)?.path == "/Users/me/code/thing.git")

        let listed = CatalogRepo(path: "home/foo", url: nil)
        #expect(!listed.isOpened)
        #expect(listed.location(root: URL(fileURLWithPath: "/r"))?.path == "/r/home/foo")
        #expect(listed.location(root: nil) == nil)
    }

    @Test func findsTheTopLevelOfARepository() async throws {
        let box = try await Sandbox()
        let inner = box.work.appendingPathComponent("a/b")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let top = try #require(await Repository.topLevel(of: inner))
        #expect(top.resolvingSymlinksInPath().path == box.work.resolvingSymlinksInPath().path)
        #expect(await Repository.topLevel(of: box.root) == nil)
        #expect(await Repository.topLevel(of: box.root.appendingPathComponent("missing")) == nil)
    }
}
