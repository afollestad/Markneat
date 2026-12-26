import Foundation
import Testing

@testable import MarkneatKit

struct LinkRenamesTests {
    private func renames(_ links: KeyValuePairs<String, String>) -> LinkRenames {
        LinkRenames(links.map { .init(old: $0.key, new: $0.value) })
    }

    private func paired(_ base: String, _ edited: String) -> LinkRenames? {
        LinkRenames(ifOnlyLinksChangedFrom: Array(base.utf8), to: Array(edited.utf8))
    }

    @Test
    func eachLinkOfAnEditIsPairedWithTheOneInItsPlace() {
        let base = "![](a.png) [b](b.pdf) <img src=c.jpg> ![](same.png) [note](Note.md) [[Note]] ![[a.png]]\n\n![][d]\n\n[d]: d.mov\n"
        let edited = """
        ![](x/a.png) [b](x/b%202.pdf) <img src="x=1/c.jpg"> ![](same.png) [note](x/Note.md) [[x/Note]] ![[x/a.png]]

        ![][d]

        [d]: x/d.mov

        """

        #expect(paired(base, edited)?.former == [
            "x/a.png": ["a.png", "x/a.png"], "x/b 2.pdf": ["b.pdf", "x/b 2.pdf"], "x=1/c.jpg": ["c.jpg", "x=1/c.jpg"],
            "x/note.md": ["note.md", "x/note.md"], "x/d.mov": ["d.mov", "x/d.mov"]
        ])
    }

    @Test(arguments: ["![](b.png) and more\n", "![](b.png) ![](a.png)\n", "\n", "![b](b.png)\n"])
    func anEditOfMoreThanWhereLinksLeadPairsNone(_ edited: String) {
        #expect(paired("![](a.png)\n", edited) == nil)
    }

    /// Two swap names here, by a third.
    @Test
    func aLinkIsFollowedThroughEachRewriteInTurn() {
        var all = renames(["a.png": "c.png"])
        all.add(renames(["b.png": "a.png"]))
        all.add(renames(["c.png": "b.png"]))

        #expect(all.former == ["a.png": ["b.png"], "b.png": ["a.png", "c.png"]])
    }

    private static let (note, other) = (URL(fileURLWithPath: "/Notes/Plan.md"), URL(fileURLWithPath: "/Notes/Diary.md"))

    private func digest(_ text: String) -> Data {
        MarkdownFileStore.digest(ofText: Array(text.utf8))
    }

    private func expect(_ old: String, _ new: String, at url: URL, in rewrites: RewriteExpectations) {
        let (base, rewritten) = (Array("![](\(old))".utf8), Array("![](\(new))".utf8))
        rewrites.expect(rewriting: base, into: rewritten, at: url, renames: [.init(old: old, new: new)], isLocked: false)
    }

    /// `text`: as written, or edited since.
    @Test(arguments: ["![](b.png)", "More\n\n![](b.png)"])
    func aNotesRenamesAreTakenOnceAndByNoOtherNote(text: String) {
        let rewrites = RewriteExpectations()
        expect("a.png", "b.png", at: Self.note, in: rewrites)

        #expect(rewrites.takeLinkRenames(of: Self.other, asOf: digest(text)) == LinkRenames())
        #expect(rewrites.takeLinkRenames(of: Self.note, asOf: digest(text)) == renames(["a.png": "b.png"]))
        #expect(rewrites.takeLinkRenames(of: Self.note, asOf: digest(text)) == LinkRenames())
    }

    /// Read just before the last of them was written.
    @Test
    func aRenameTheTextReadLacksWaits() {
        let rewrites = RewriteExpectations()
        expect("a.png", "b.png", at: Self.note, in: rewrites)
        #expect(rewrites.takeLinkRenames(of: Self.note, asOf: digest("![](a.png)")) == LinkRenames())
        expect("b.png", "c.png", at: Self.note, in: rewrites)

        #expect(rewrites.takeLinkRenames(of: Self.note, asOf: digest("![](b.png)")) == renames(["a.png": "b.png"]))
        #expect(rewrites.takeLinkRenames(of: Self.note, asOf: digest("![](c.png)")) == renames(["b.png": "c.png"]))
    }

    /// Those that came since, in other folders, and of notes still to be read stay.
    @Test
    func onlyRenamesAlreadyFollowedAreForgotten() {
        let rewrites = RewriteExpectations()
        let outside = URL(fileURLWithPath: "/Notes 2/Plan.md")
        for note in [Self.note, Self.other, outside] {
            expect("a.png", "b.png", at: note, in: rewrites)
        }
        let count = rewrites.linkRenameCount
        expect("b.png", "c.png", at: Self.note, in: rewrites)

        rewrites.forgetLinkRenames(in: URL(fileURLWithPath: "/Notes", isDirectory: true), before: count, except: [Self.other])

        #expect(rewrites.takeLinkRenames(of: Self.note, asOf: Data()) == renames(["b.png": "c.png"]))
        #expect(rewrites.takeLinkRenames(of: Self.other, asOf: Data()) == renames(["a.png": "b.png"]))
        #expect(rewrites.takeLinkRenames(of: outside, asOf: Data()) == renames(["a.png": "b.png"]))
    }
}
