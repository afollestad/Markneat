import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

struct SharedMediaTests {
    struct Case: Sendable {
        let markdown: String
        let path: String
        let expected: Set<String>
    }

    static let cases = [
        Case(markdown: "![A](a.png)", path: "Trip/Plan.md", expected: ["trip/a.png"]),
        Case(markdown: "![A](Media/My%20Map.PNG)", path: "Trip/Plan.md", expected: ["trip/media/my map.png"]),
        Case(markdown: "<img src=\"./Media/b.png\">", path: "Plan.md", expected: ["media/b.png"]),
        Case(markdown: "![A](Media/../a.png)", path: "Trip/Plan.md", expected: ["trip/a.png"]),
        Case(markdown: "![A](../a.png)", path: "Trip/Plan.md", expected: []),
        Case(markdown: "![A](../../a.png)", path: "Plan.md", expected: []),
        Case(markdown: "![A](/tmp/a.png) ![B](https://example.com/b.png)", path: "Plan.md", expected: []),
        Case(markdown: "[A](a.png)", path: "Plan.md", expected: [])
    ]

    private let root = URL(fileURLWithPath: "/workspaces/Notes", isDirectory: true)

    @Test(arguments: cases)
    func mediaAtOrBelowTheNotesFolder(_ test: Case) {
        let links = SharedMedia.links(in: SourceBuffer(bytes: Array(test.markdown.utf8)), at: test.path, in: root)
        #expect(Set(links.filter { $0.isShown && $0.isInReach }.compactMap(\.path).map(SharedMedia.key)) == test.expected)
    }

    /// As in iOS storage, which is under `/private`.
    @Test
    func aPictureThatsGoneIsInReachInAFolderWithTwoSpellings() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let path = folder.url.standardizedFileURL.path
        try #require(path.hasPrefix("/var/"))
        let root = URL(fileURLWithPath: "/private" + path, isDirectory: true)
        let links = SharedMedia.links(in: SourceBuffer(bytes: Array("![](assets/a.png)".utf8)), at: "Plan.md", in: root)
        #expect(links.map(\.path) == ["assets/a.png"] && links.allSatisfy(\.isInReach))
    }

    /// By its name alone, as where it leads changes when the note moves.
    @Test(arguments: ["Trips/Plan.md", "Work/2026/Plan.md"])
    func aLinkIsNamedAsWritten(_ path: String) {
        let text = "![](../A%20b.png#page) ![](x/%CC%88y/../b.png)\n\n```\n![](c.pdf)\n```\n\n[D](d.pdf) [E](e.md) ![](f.txt)\n"
        let links = SharedMedia.links(in: SourceBuffer(bytes: Array(text.utf8)), at: path, in: root)
        #expect(Set(links.filter(\.isShown).map(\.name)) == ["../a b.png", "x/\u{308}y/../b.png", "f.txt"])
        #expect(Set(links.filter { !$0.isShown }.map(\.name)) == ["c.pdf", "d.pdf", "e.md"])
    }
}
