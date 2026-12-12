import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Footnotes shown in place: rendered (their label's marker, what they say, a link back) until the caret goes into one,
/// which shows its source to edit until the keyboard goes elsewhere, as HTML blocks do.
extension EditorWindowTests {
    /// The text leaf `leaf`'s block shows.
    private func shown(_ editing: Editing, leaf: Int) -> String? {
        Self.view(editing, leaf: leaf)?.string
    }

    /// A note shows its marker, what it says, and a link back, taking no typing, until the caret goes into it; edited,
    /// it shows rendered again once the caret leaves.
    @Test
    func aNoteShowsRenderedUntilTheCaretGoesIntoIt() throws {
        let editing = Editing("A claim[^1].\n\n[^1]: The *note*.\n\nAfter.\n")
        defer { editing.close() }
        #expect(editing.list.engine.showsRendered(editing.document.leaves[1]))
        #expect(shown(editing, leaf: 1) == "\u{FFFC}\tThe note. \u{21A9}\u{FE0E}")
        let view = try #require(Self.view(editing, leaf: 1))
        #expect(!view.isEditable)
        let storage = try #require(view.textStorage)
        #expect(FootnoteCell.at(0, in: storage)?.label == "1")
        #expect(storage.attribute(SemanticAttributes.footnoteBacklink, at: storage.length - 2, effectiveRange: nil) as? String == "1")
        #expect(storage.attribute(SemanticAttributes.footnoteBacklink, at: storage.length - 3, effectiveRange: nil) == nil)
        editing.place(1, 6)
        #expect(shown(editing, leaf: 1) == "[^1]: The *note*.")
        #expect(editing.list.engine.revealedBlock == editing.document.leaves[1].id)
        editing.type("x")
        #expect(editing.text(1) == "[^1]: xThe *note*.")
        editing.place(2, 0)
        #expect(editing.list.engine.revealedBlock == nil)
        #expect(shown(editing, leaf: 1) == "\u{FFFC}\txThe note. \u{21A9}\u{FE0E}")
        #expect(editing.markdown == "A claim[^1].\n\n[^1]: xThe *note*.\n\nAfter.\n")
    }

    /// A block typed into a note, or a note's typed into rendering, goes on showing its source while it's typed in.
    @Test
    func aBlockTypedIntoANoteKeepsShowingItsSource() throws {
        let editing = Editing("Text[^1].\n\n[1]: /u\n\n[^2]: Two.\n\n    ***\n\nAfter.\n")
        defer { editing.close() }
        editing.place(1, 1)
        editing.type("^")
        #expect(editing.document.leaves[1].kind == .raw(.footnoteDefinition))
        editing.type("x")
        #expect(editing.markdown.hasPrefix("Text[^1].\n\n[^x1]: /u\n"))
        #expect(try #require(Self.view(editing, leaf: 1)).isEditable)
        let note = editing.text(2).count
        editing.place(2, note)
        for _ in 0..<3 {
            editing.press(#selector(NSResponder.deleteBackward(_:)))
        }
        #expect(BlockRenderer.rendersSource(editing.document.leaves[2], in: editing.document))
        #expect(editing.list.engine.holdsCaret(2))
        editing.place(3, 0)
        #expect(shown(editing, leaf: 2)?.hasPrefix("\u{FFFC}\tTwo.") == true)
    }

    /// A note of several blocks shows each, the list it holds with its markers.
    @Test
    func aNoteShowsEachOfItsBlocks() {
        let editing = Editing("Text[^1][^b].\n\n[^1]: First.\n\n    - item\n\n    `code`[^b] after.\n\n[^b]: Two.\n")
        defer { editing.close() }
        #expect(shown(editing, leaf: 1) == "\u{FFFC}\tFirst.\n•\titem\ncode\u{FFFC} after. \u{21A9}\u{FE0E}")
    }

    /// Notes one block holds, one after the other, show each with its marker and link back.
    @Test
    func notesInOneBlockShowOneAfterTheOther() {
        let editing = Editing("Text[^a][^b].\n\n[^a]: One.\n[^b]: Two.\n")
        defer { editing.close() }
        #expect(editing.document.leaves.count == 2)
        #expect(shown(editing, leaf: 1) == "\u{FFFC}\tOne. \u{21A9}\u{FE0E}\n\u{FFFC}\tTwo. \u{21A9}\u{FE0E}")
    }

    /// A note holding a block the editor shows only as written (a table, HTML, a divider) shows its source, which takes
    /// the caret as any block's.
    @Test(arguments: [
        "[^1]: Note.\n\n    | a |\n    | - |\n",
        "[^1]: Note.\n\n    <div>x</div>\n",
        "[^1]: Note.\n\n    ***\n"
    ])
    func aNoteHoldingWhatTheEditorDoesntRenderShowsItsSource(_ note: String) throws {
        let editing = Editing("Text[^1].\n\n" + note)
        defer { editing.close() }
        #expect(!editing.list.engine.showsRendered(editing.document.leaves[1]))
        let view = try #require(Self.view(editing, leaf: 1))
        #expect(view.isEditable)
        #expect(view.string.hasPrefix("[^1]: Note."))
    }

    /// A marker a note names shows as one once its note is defined, though the edit didn't touch the note.
    @Test
    func aNoteShowsAMarkerDefinedLater() {
        let editing = Editing("Text[^1].\n\n[^1]: See [^b].\n\n[b]: /u\n")
        defer { editing.close() }
        #expect(shown(editing, leaf: 1) == "\u{FFFC}\tSee [^b]. \u{21A9}\u{FE0E}")
        editing.place(2, 1)
        editing.type("^")
        #expect(editing.document.references.definesFootnote("b"))
        #expect(shown(editing, leaf: 1) == "\u{FFFC}\tSee \u{FFFC}. \u{21A9}\u{FE0E}")
    }

    /// A link a note names through a definition shows as one once the definition is typed, though the edit didn't
    /// touch the note.
    @Test
    func aNoteShowsALinkDefinedLater() {
        let editing = Editing("Text[^1].\n\n[^1]: See [site].\n\n[sit]: /u\n")
        defer { editing.close() }
        let link = { (editing: Editing) -> Bool in
            guard let storage = Self.view(editing, leaf: 1)?.textStorage else {
                return false
            }
            let offset = (storage.string as NSString).range(of: "site").location
            return storage.attribute(.toolTip, at: offset, effectiveRange: nil) as? String == "/u"
        }
        #expect(shown(editing, leaf: 1) == "\u{FFFC}\tSee [site]. \u{21A9}\u{FE0E}")
        #expect(!link(editing))
        editing.place(2, 4)
        editing.type("e")
        #expect(editing.document.references.definitions["site"] != nil)
        #expect(shown(editing, leaf: 1) == "\u{FFFC}\tSee site. \u{21A9}\u{FE0E}")
        #expect(link(editing))
    }
}
