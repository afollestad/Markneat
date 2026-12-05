import Foundation
import Testing

@testable import MarkneatKit

/// The footnotes outputs show, gathered and numbered (`MarkdownDocument.footnoteNotes`).
struct FootnoteNotesTests {
    private func notes(_ markdown: String, keepingUnreferenced: Bool = false) -> FootnoteNotes {
        MarkdownParser.parse(SourceBuffer(markdown)).footnoteNotes(keepingUnreferenced: keepingUnreferenced)
    }

    private func summary(_ notes: FootnoteNotes) -> [String] {
        notes.notes.map { "\($0.number) \($0.label) x\($0.references)" }
    }

    /// Notes are numbered by where each is first named, in a heading or a table's cell too, whatever their labels and
    /// wherever they're written; a label names its note whatever its case.
    @Test
    func notesAreNumberedByWhereTheyAreFirstNamed() {
        let gathered = notes("""
            [^z]: Last written first.

            # Title[^b]

            Text[^a] and[^B] again, then[^z].

            | A[^a] |
            | - |
            | B[^z] |

            [^a]: A.
            [^b]: B.

            """)
        #expect(summary(gathered) == ["1 b x2", "2 a x2", "3 z x2"])
        #expect(gathered.number(of: "B") == 1)
        #expect(gathered.number(of: "z") == 3)
        #expect(gathered.number(of: "nope") == nil)
    }

    /// A note only another note names is numbered after those the text names, in the order the notes come to it; a
    /// note naming itself, or one that names it, counts those markers too.
    @Test
    func notesNamedOnlyInNotesFollowTheTexts() {
        let gathered = notes("""
            Text[^1] and[^2].

            [^deep]: Deep, back to[^1].
            [^2]: Two names[^inner].
            [^1]: One names[^deep] and itself[^1].
            [^inner]: Inner.

            """)
        #expect(summary(gathered) == ["1 1 x3", "2 2 x1", "3 deep x1", "4 inner x1"])
    }

    /// A note nothing names is left out, with what only it names, unless asked for; then it follows the others as
    /// written. A label's first definition is its note.
    @Test
    func unnamedNotesAreLeftOutUnlessAskedFor() {
        let markdown = """
            Text[^a].

            [^unused]: Unused, naming[^only].
            [^a]: A.
            [^only]: Only the unused one names this.

            [^a]: A again.

            """
        #expect(summary(notes(markdown)) == ["1 a x1"])
        #expect(summary(notes(markdown, keepingUnreferenced: true)) == ["1 a x1", "2 unused x0", "3 only x1"])
        #expect(notes("No notes here, only [^text].\n").notes.isEmpty)
    }

    /// Each note is read as its blocks, its links through the document's definitions.
    @Test
    func notesAreReadAsBlocks() throws {
        let gathered = notes("Text[^1].\n\n[^1]: See [the site][s].\n\n    - A list\n\n[s]: https://example.com\n")
        let blocks = try #require(gathered.notes.first?.blocks)
        #expect(blocks.leaves.map(\.kind) == [.paragraph, .paragraph])
        #expect(blocks.leaves.last?.containers.depth == 1)
        let links = blocks.content(at: 0).asInline.spans.compactMap { span -> String? in
            if case .link(let link) = span.style {
                return link.destination
            }
            return nil
        }
        #expect(links == ["https://example.com"])
    }

    /// A copy's markers are numbered with the notes it brings along (`DocumentFragment.footnoteSources()`), read with
    /// the definitions of the document it was copied from.
    @Test
    func aCopysNotesComeFromItsSources() throws {
        let markdown = "A claim[^n] and[^m].\n\n[^m]: Second, see [s].\n[^n]: First.\n\n[s]: https://example.com\n"
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        let end = DocumentPosition(index: 0, offset: document.content(at: 0).length)
        let fragment = document.fragment(from: DocumentPosition(index: 0, offset: 0), to: end)
        #expect(fragment.document.footnoteNotes(keepingUnreferenced: true).notes.isEmpty)
        let gathered = fragment.document.footnoteNotes(keepingUnreferenced: true, sources: fragment.footnoteSources())
        #expect(summary(gathered) == ["1 n x1", "2 m x1"])
        let second = try #require(gathered.notes.last?.blocks)
        #expect(HTMLRenderer.html(of: second) == "<p>Second, see <a href=\"https://example.com\">s</a>.</p>\n")
    }
}
