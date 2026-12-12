import Testing
@testable import RamalCore

@Suite struct ManifestTests {
    let sample = """
        path;url;team
        home/gymplan.git;git@github.com:me/gymplan.git;home
        home/haber.git;;home
        work/_archived/old;git@example.com:w/old.git;work
        """

    @Test func parsesByPositionWithDefaults() throws {
        let repos = try Manifest.parse(sample)
        #expect(repos.count == 3)
        #expect(repos[0].path == "home/gymplan.git")
        #expect(repos[0].url == "git@github.com:me/gymplan.git")
        #expect(repos[0].name == "gymplan")
        #expect(repos[0].group == "home")
        #expect(repos[0].metadata == [MetadataField(key: "team", value: "home")])
        #expect(repos[2].name == "old")
        #expect(repos[2].group == "work/_archived")
    }

    @Test func emptyURLIsNil() throws {
        #expect(try Manifest.parse(sample)[1].url == nil)
    }

    @Test func parsesNamedColumnsInAnyOrder() throws {
        let text = "owner,remote,dir\nann,https://x/y.git,a/b\n"
        let repos = try Manifest.parse(text, format: ManifestFormat(delimiter: ",", pathColumn: "dir", urlColumn: "remote"))
        #expect(repos == [CatalogRepo(path: "a/b", url: "https://x/y.git", metadata: [MetadataField(key: "owner", value: "ann")])])
    }

    @Test func missingNamedColumnThrows() {
        #expect(throws: ManifestError.missingColumn("dir")) {
            try Manifest.parse(sample, format: ManifestFormat(pathColumn: "dir"))
        }
        #expect(throws: ManifestError.missingColumn("remote")) {
            try Manifest.parse(sample, format: ManifestFormat(urlColumn: "remote"))
        }
    }

    @Test func emptyTextThrows() {
        #expect(throws: ManifestError.empty) { try Manifest.parse(" \n\n") }
    }

    @Test func toleratesCRLFBlankLinesShortRowsAndDuplicates() throws {
        let text = "path;url;tag\r\n\r\na/one\r\n  \r\na/two;u2\r\na/one;dup;x\r\n;no-path;x\r\n"
        let repos = try Manifest.parse(text)
        #expect(repos.map(\.path) == ["a/one", "a/two"])
        #expect(repos[0].url == nil)
        #expect(repos[0].metadata == [MetadataField(key: "tag", value: "")])
        #expect(repos[1].url == "u2")
    }

    @Test func pathsThatLeaveTheRootAreSkipped() throws {
        let text = "path\n../x\na/../../b\n.\n..\na/./b\na//b\n/abs/ok\nfine/repo\n"
        #expect(try Manifest.parse(text).map(\.path) == ["abs/ok", "fine/repo"])
    }

    @Test func tabSeparatedRowWithEmptyFirstFieldKeepsItsColumns() throws {
        let text = "team\tpath\turl\n\ta/b\tgit@x:me/b.git\n"
        let repos = try Manifest.parse(text, format: ManifestFormat(delimiter: "\t", pathColumn: "path", urlColumn: "url"))
        #expect(repos == [CatalogRepo(path: "a/b", url: "git@x:me/b.git", metadata: [MetadataField(key: "team", value: "")])])
    }

    @Test func topLevelRepoHasNoGroupAndEmptyPathDoesNotTrap() {
        #expect(CatalogRepo(path: "top", url: nil).group == "")
        #expect(CatalogRepo(path: "", url: nil).group == "")
    }

    @Test func topGroupIsTheFirstFolderOfTheGroup() {
        #expect(CatalogRepo(path: "work/_archived/old", url: nil).topGroup == "work")
        #expect(CatalogRepo(path: "home/app", url: nil).topGroup == "home")
        #expect(CatalogRepo(path: "top", url: nil).topGroup == "")
    }

    @Test func reposUnderAnUnderscoreGroupAreSetAside() {
        #expect(CatalogRepo(path: "work/_archived/old", url: nil).isSetAside)
        #expect(CatalogRepo(path: "_old/deep/repo", url: nil).isSetAside)
        #expect(!CatalogRepo(path: "home/app", url: nil).isSetAside)
        // The mark is on groups, not on the repository's own name.
        #expect(!CatalogRepo(path: "home/_app", url: nil).isSetAside)
        #expect(!CatalogRepo(path: "/Users/me/_x/repo", url: nil).isSetAside)
    }

    @Test func singleColumnManifestHasNoURL() throws {
        let repos = try Manifest.parse("path\nx/y\n")
        #expect(repos == [CatalogRepo(path: "x/y", url: nil)])
    }

    @Test func headerListsColumnNames() {
        #expect(Manifest.header(sample, delimiter: ";") == ["path", "url", "team"])
        #expect(Manifest.header("", delimiter: ";").isEmpty)
    }

    @Test func templateValuesIncludeEveryColumn() throws {
        let repo = try Manifest.parse(sample)[0]
        let values = repo.values(pathColumn: "path", urlColumn: "url")
        #expect(values == [
            "path": "home/gymplan.git", "url": "git@github.com:me/gymplan.git", "team": "home",
        ])
    }

    @Test func quotedFieldsKeepDelimitersQuotesAndNewlines() throws {
        let text = "path,url,note\n\"a/b\",\"git@x:me/b.git\",\"one, two\"\nc/d,,\"say \"\"hi\"\"\nthen leave\"\n"
        let repos = try Manifest.parse(text, format: ManifestFormat(delimiter: ","))
        #expect(repos == [
            CatalogRepo(path: "a/b", url: "git@x:me/b.git", metadata: [MetadataField(key: "note", value: "one, two")]),
            CatalogRepo(path: "c/d", url: nil, metadata: [MetadataField(key: "note", value: "say \"hi\"\nthen leave")]),
        ])
    }

    @Test func quotedHeaderNames() {
        #expect(Manifest.header("\"my path\",\"url\"\nx,y\n", delimiter: ",") == ["my path", "url"])
    }

    @Test func delimiterIsDetectedFromTheHeaderByDefault() throws {
        #expect(try Manifest.parse("path,url\na/b,u\n").map(\.url) == ["u"])
        #expect(try Manifest.parse("path;url\na/b;u\n").map(\.url) == ["u"])
        #expect(try Manifest.parse("path\turl\na/b\tu\n").map(\.url) == ["u"])
        #expect(try Manifest.parse("path|url\na/b|u\n").map(\.url) == ["u"])
        // A comma inside a quoted header name does not count.
        #expect(Manifest.header("\"a,b\";c\n", delimiter: nil) == ["a,b", "c"])
        #expect(try Manifest.parse("path\nx/y\n").map(\.path) == ["x/y"])
    }

    @Test func treeNestsGroupsAndSortsGroupsFirst() throws {
        let repos = try Manifest.parse("p\nb/r2\na/_x/r.git\na/zeta\na/Alpha\ntop\n")
        let tree = CatalogTree.build(repos)
        #expect(tree.map(\.name) == ["a", "b", "top"])
        #expect(tree[0].isGroup)
        #expect(!tree[2].isGroup)
        #expect(tree[0].children.map(\.name) == ["_x", "Alpha", "zeta"])
        #expect(tree[0].children[0].children.map(\.id) == ["a/_x/r.git"])
        #expect(tree[0].children[0].children[0].name == "r")
        #expect(tree[0].repos.count == 3)
        #expect(Set(tree.flatMap(\.repos).map(\.path)) == Set(repos.map(\.path)))
    }
}
