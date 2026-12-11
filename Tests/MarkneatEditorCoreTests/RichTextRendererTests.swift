import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditorCore

/// A rich-text copy, read back as an app pasting it reads it: its footnotes numbered and gathered as a page's are, and
/// its list markers.
@Suite
struct RichTextRendererTests {
    private let theme = EditorTheme(textSize: 20, accent: .systemRed)

    private func pasted(_ document: MarkdownDocument, footnotes: [String: String] = [:]) throws -> NSAttributedString {
        let rtf = try #require(RichTextRenderer.rtf(of: document, footnotes: footnotes, theme: theme))
        return try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
    }

    private func pasted(_ markdown: String) throws -> NSAttributedString {
        try pasted(MarkdownParser.parse(SourceBuffer(markdown)))
    }

    /// Each marker pastes as its note's number, by where it's first named and whatever its label, small and raised; the
    /// notes follow the text as a numbered list, a note's later blocks under its first.
    @Test
    func markersPasteNumberedAndNotesListed() throws {
        let copied = try pasted("See this[^b] and that[^a].\n\n[^a]: First *written*.\n\n[^b]: Second.\n\n    More of it.\n")
        let text = copied.string as NSString
        #expect(text as String == "See this1 and that2.\n\u{200B}\n1. Second.\nMore of it.\n2. First written.")
        let body = try #require(copied.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        let marker = try #require(copied.attribute(.font, at: 8, effectiveRange: nil) as? NSFont)
        #expect(body.pointSize == 20)
        #expect(marker.pointSize == (20 * EditorMetrics.footnoteScale).rounded())
        #expect((copied.attribute(.baselineOffset, at: 8, effectiveRange: nil) as? CGFloat ?? 0) > 0)
        #expect(copied.attribute(.baselineOffset, at: 9, effectiveRange: nil) == nil)
        let more = try #require(copied.attribute(.paragraphStyle, at: text.range(of: "More").location, effectiveRange: nil) as? NSParagraphStyle)
        #expect(more.firstLineHeadIndent > 0)
    }

    /// A copy of text alone brings the notes it names from the document it was copied from, and a copy of a note alone
    /// pastes the note, with no rule above it.
    @Test
    func aCopyPastesTheNotesItNamesOrHolds() throws {
        let document = MarkdownParser.parse(SourceBuffer("A claim[^n].\n\n[^n]: The *note*.\n"))
        let claim = document.fragment(blocks: 0..<1)
        #expect(try pasted(claim.document, footnotes: claim.footnoteSources()).string == "A claim1.\n\u{200B}\n1. The note.")
        let note = document.fragment(blocks: 1..<2)
        #expect(try pasted(note.document, footnotes: note.footnoteSources()).string == "1. The note.")
    }

    /// A note that starts with a list pastes its number and then the item's marker, a bullet nested in the note's item;
    /// a note written inside a list item leaves none of that item behind.
    @Test
    func aNoteStartingWithAListKeepsItsNumber() throws {
        let copied = try pasted("Text[^1].\n\n[^1]: - item\n    - other\n\n- [^2]: Unnamed.\n")
        #expect(copied.string == "Text1.\n\u{200B}\n1. ◦ item\n◦ other\n2. Unnamed.")
    }

    /// A copy that starts at a nested item shows that item's marker alone, not those of the items around it, whose text
    /// it left behind.
    @Test
    func aCopyStartingAtANestedItemShowsItsMarkerAlone() throws {
        let document = MarkdownParser.parse(SourceBuffer("- a\n  - b\n  - c\n- d\n"))
        #expect(try pasted(document.fragment(blocks: 1..<4).document).string == "◦ b\n◦ c\n• d")
    }

    /// A list's number or bullet pastes in the text's face, unlinked, whatever its item starts with: a note often
    /// starts with a link or a title in italics.
    @Test
    func aMarkerPastesPlainBeforeStyledText() throws {
        let copied = try pasted("Text[^a].\n\n[^a]: [Smith 2020](https://example.com) argues.\n\n- *Principia*, 1687.\n")
        let text = copied.string as NSString
        #expect(text as String == "Text1.\n• Principia, 1687.\n\u{200B}\n1. Smith 2020 argues.")
        for marker in ["• ", "1. "] {
            let start = text.range(of: marker).location
            let font = try #require(copied.attribute(.font, at: start, effectiveRange: nil) as? NSFont)
            #expect(!font.fontDescriptor.symbolicTraits.contains(.italic), "\(marker)")
            #expect(copied.attribute(.link, at: start, effectiveRange: nil) == nil, "\(marker)")
        }
        #expect(copied.attribute(.link, at: text.range(of: "Smith").location, effectiveRange: nil) != nil)
    }

    /// A table row holding a marker pastes as its source, as its table's other rows do, but for the marker's number in
    /// place of its label: no escapes or tags a save would write for text that wouldn't read back. Rows copied without
    /// their header paste without the empty one the copy gives them.
    @Test
    func aTableRowPastesItsMarkerNumbered() throws {
        let document = MarkdownParser.parse(SourceBuffer(
            "| A | B |\n| - | - |\n| __Total__ (2023)[^n] | $1,200.50 2 * 3 a_b |\n| p | q < r |\n\n[^n]: Note.\n"
        ))
        #expect(try pasted(document).string == "| A | B |\n| __Total__ (2023)[^1] | $1,200.50 2 * 3 a_b |\n| p | q < r |\n\u{200B}\n1. Note.")
        let rows = document.fragment(blocks: 2..<4)
        #expect(try pasted(rows.document, footnotes: rows.footnoteSources()).string
            == "| __Total__ (2023)[^1] | $1,200.50 2 * 3 a_b |\n| p | q < r |\n\u{200B}\n1. Note.")
    }
}
