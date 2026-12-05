import Foundation
import Testing

@testable import MarkneatKit

/// A document as paper shows its footnotes (`MarkdownDocument.gatheringFootnotes()`).
struct GatheredFootnotesTests {
    /// Each leaf as `depth kind: text`, a marker shown as `{label}`, a list's item with the number it shows.
    private func outline(_ document: MarkdownDocument) -> [String] {
        document.leaves.indices.map { index in
            let leaf = document.leaves[index]
            let texts = document.content(at: index).inlineParts.map { inline in
                var text = inline.text
                for span in inline.spans.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
                    if case .footnoteReference(let label) = span.style {
                        let units = Array(text.utf16)
                        text = String(decoding: units[..<span.range.lowerBound], as: UTF16.self) + "{\(label)}"
                            + String(decoding: units[span.range.upperBound...], as: UTF16.self)
                    }
                }
                return text
            }
            let number = leaf.containers.depth > 0 ? document.shownNumber(ofItemAt: 0, around: index).map { "#\($0) " } ?? "" : ""
            let kind = "\(leaf.kind)".prefix { $0 != "(" }
            return "\(leaf.containers.depth) \(number)\(kind): \(texts.joined(separator: " | "))"
        }
    }

    /// Markers take their notes' numbers, in a heading, a table and the notes themselves; the notes leave where they're
    /// written for a numbered list after a rule, each holding all of its blocks; one nothing names is left out.
    @Test
    func notesAreNumberedAndListedAfterTheText() throws {
        let document = MarkdownParser.parse(SourceBuffer("""
            [^unused]: Nobody names this.

            # Title[^b]

            [^a]: A, citing[^b] and[^c].

                - with a list

            Text[^a] and[^B].

            | H[^a] |
            | - |

            [^b]: B.
            [^c]: C.

            """))
        let gathered = document.gatheringFootnotes()
        #expect(outline(gathered.document) == [
            "0 heading: Title{1}",
            "0 paragraph: Text{2} and{1}.",
            "0 tableRow: H{2}",
            "0 tableRow: ",
            "0 thematicBreak: ",
            "1 #1 paragraph: B.",
            "1 #2 paragraph: A, citing{1} and{3}.",
            "2 #2 paragraph: with a list",
            "1 #3 paragraph: C."
        ])
        let rule = try #require(gathered.rule)
        #expect(gathered.document.leaves[4].id == rule)
    }

    /// The rule follows the last block that says something: the empty paragraph the editor keeps at the end for the
    /// caret, after a note there, would leave a gap above it.
    @Test
    func theRuleFollowsTheTextPastEmptyParagraphsAtTheEnd() {
        var document = MarkdownParser.parse(SourceBuffer("Text[^1].\n\n[^1]: A note.\n"))
        document.insertParagraph(after: 1)
        document.insertParagraph(after: 2)
        #expect(outline(document.gatheringFootnotes().document) == ["0 paragraph: Text{1}.", "0 thematicBreak: ", "1 #1 paragraph: A note."])
    }

    /// A rule a writer put above their notes is the notes' rule, as in a page: paper shows no second one. One inside a
    /// quote, or above more text, isn't.
    @Test
    func aRuleTheTextEndsInIsTheNotesRule() {
        var document = MarkdownParser.parse(SourceBuffer("Text[^1].\n\n---\n\n[^1]: A note.\n"))
        // As a divider made in the editor leaves it: an empty paragraph under the rule.
        document.insertParagraph(after: 1)
        let gathered = document.gatheringFootnotes()
        #expect(outline(gathered.document) == ["0 paragraph: Text{1}.", "0 thematicBreak: ", "1 #1 paragraph: A note."])
        #expect(gathered.document.leaves[1].id == gathered.rule)

        let quoted = MarkdownParser.parse(SourceBuffer("Text[^1].\n\n> ---\n\n[^1]: A note.\n")).gatheringFootnotes().document
        #expect(outline(quoted) == ["0 paragraph: Text{1}.", "1 thematicBreak: ", "0 thematicBreak: ", "1 #1 paragraph: A note."])
        let above = MarkdownParser.parse(SourceBuffer("Text[^1].\n\n---\n\nMore.\n\n[^1]: A note.\n")).gatheringFootnotes().document
        #expect(outline(above)
            == ["0 paragraph: Text{1}.", "0 thematicBreak: ", "0 paragraph: More.", "0 thematicBreak: ", "1 #1 paragraph: A note."])
    }

    /// A copy's notes are gathered too (rich text): one nothing names is kept, after the named ones, and one the copy
    /// names but doesn't hold comes from `sources`.
    @Test
    func aCopyKeepsUnnamedNotesAndBringsNamedOnes() {
        let document = MarkdownParser.parse(SourceBuffer("Text[^a].\n\n[^a]: Named.\n\n[^b]: Unnamed.\n"))
        #expect(outline(document.gatheringFootnotes().document) == ["0 paragraph: Text{1}.", "0 thematicBreak: ", "1 #1 paragraph: Named."])
        #expect(outline(document.gatheringFootnotes(keepingUnreferenced: true).document)
            == ["0 paragraph: Text{1}.", "0 thematicBreak: ", "1 #1 paragraph: Named.", "1 #2 paragraph: Unnamed."])
        let copy = document.fragment(blocks: 0..<1)
        #expect(outline(copy.document.gatheringFootnotes(keepingUnreferenced: true, sources: copy.footnoteSources()).document)
            == ["0 paragraph: Text{1}.", "0 thematicBreak: ", "1 #1 paragraph: Named."])
    }

    /// A document with no footnotes is shown as it is, and one whose notes nothing names without them or a rule.
    @Test
    func aDocumentNamingNoNoteGetsNoList() {
        let plain = MarkdownParser.parse(SourceBuffer("# Title\n\nText [^1] here.\n"))
        let same = plain.gatheringFootnotes()
        #expect(same.rule == nil)
        #expect(outline(same.document) == outline(plain))

        let unnamed = MarkdownParser.parse(SourceBuffer("Text.\n\n[^1]: Nobody names this.\n")).gatheringFootnotes()
        #expect(unnamed.rule == nil)
        #expect(outline(unnamed.document) == ["0 paragraph: Text."])
    }

    /// Paper numbers a document's notes as its exported page does: every marker shows a number of a note listed, and
    /// the list has an item for each note the page shows.
    @Test(arguments: Fixtures.all)
    func paperNumbersNotesAsAPageDoes(_ fixture: Fixtures.Document) throws {
        let document = MarkdownParser.parse(fixture.source)
        let notes = document.footnoteNotes(keepingUnreferenced: false).notes
        let gathered = document.gatheringFootnotes()
        guard let rule = gathered.rule else {
            #expect(notes.isEmpty)
            return
        }
        let leaves = Array(gathered.document.leaves)
        let start = try #require(leaves.firstIndex { $0.id == rule })
        let items = leaves[(start + 1)...].compactMap { $0.containers.frames.first?.listItem?.itemID }
        #expect(leaves[(start + 1)...].allSatisfy { $0.containers.depth > 0 })
        #expect(Set(items).count == notes.count)
        for index in leaves.indices {
            for inline in gathered.document.content(at: index).inlineParts {
                for span in inline.spans {
                    if case .footnoteReference(let label) = span.style {
                        #expect(Int(label).map { (1...notes.count).contains($0) } == true, "\(label)")
                    }
                }
            }
        }
    }
}
