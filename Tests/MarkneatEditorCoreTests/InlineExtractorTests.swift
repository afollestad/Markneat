import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditorCore

/// A block's edited text back to its content: what rendering puts on the text, extraction must read back exactly.
@MainActor
struct InlineExtractorTests {
    private let theme = EditorTheme(textSize: 15, accent: .systemRed)

    nonisolated static let paragraphs = [
        "Plain words.",
        "**bold** *italic* ***both*** __under__ _score_ `code` ``two `ticks` here``",
        "~~struck~~ <u>underlined</u> <strong>html bold</strong> <em>html em</em>",
        "[inline](https://example.com \"Title\") <https://auto.example.com> and https://bare.example.com",
        "A [reference][ref] link.\n\n[ref]: https://example.com/ref",
        "Soft\nbreak, hard\\\nbreak, spaces  \nbreak, html<br>break.",
        "An ![image](garden.png \"Garden\") and <img src=\"a.png\" width=\"40\" height=\"20\" alt=\"tagged\">.",
        "Raw <span>html</span> and a footnote[^1].\n\n[^1]: Note.",
        "Nested **bold with *italic* and `code` inside** done.",
        "Escapes: \\*not italic\\*, \\[not a link\\], 3 \\< 4."
    ]

    /// Rendering and extracting gives back the content the parser made, origins included.
    @Test(arguments: paragraphs)
    func extractsWhatWasRendered(_ markdown: String) {
        let document = MarkdownParser.parse(SourceBuffer(markdown + "\n"))
        let leaf = document.leaves[0]
        guard case .inline(let content) = LeafContentReader.content(of: leaf, in: document) else {
            Issue.record("Expected inline content")
            return
        }
        let rendered = BlockRenderer.render(leaf, segment: 0, segments: 1, in: document, theme: theme).text
        let extracted = InlineExtractor.inline(from: rendered)
        #expect(extracted.text == content.text)
        #expect(Set(extracted.spans.map(Self.describe)) == Set(content.spans.map(Self.describe)))
        #expect(extracted.spans.count == content.spans.count)
        #expect(extracted.origins == content.origins)
    }

    /// A block's text is read once into a string of its own and the UTF-16 units its spans and origins are checked
    /// against, which agree unit for unit: a lone surrogate (which a paste can leave) reads as U+FFFD in both.
    @Test
    func readsTextAndOffsetsAlikePastALoneSurrogate() throws {
        let document = MarkdownParser.parse(SourceBuffer("**b**\n"))
        let strong = try #require(document.content(at: 0).asInline.spans.first)
        // Made as an `NSString`: a Swift string would repair the surrogate itself.
        let units: [unichar] = [0x61, 0xD800, 0x62, 0x20, 0xD83C, 0xDF3F]
        let text = NSMutableAttributedString(string: NSString(characters: units, length: units.count) as String)
        text.addAttribute(SemanticAttributes.spanKey(0), value: SpanToken(strong.style), range: NSRange(location: 2, length: 1))
        let native = InlineExtractor.native(text)
        #expect(native.string == "a\u{FFFD}b \u{1F33F}")
        #expect(native.units == Array(native.string.utf16))
        let extracted = InlineExtractor.inline(from: text)
        #expect(extracted.text == native.string)
        #expect(extracted.spans == [InlineSpan(2..<3, strong.style)])
    }

    /// Typing inside a bold run makes it longer, and the run's origin, which no longer matches, goes.
    @Test
    func typingExtendsTheSpanAndDropsItsOrigin() throws {
        let document = MarkdownParser.parse(SourceBuffer("a __bold__ b\n"))
        let rendered = NSMutableAttributedString(
            attributedString: BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme).text
        )
        let attributes = rendered.attributes(at: 3, effectiveRange: nil)
        rendered.insert(NSAttributedString(string: "er", attributes: attributes), at: 6)
        let extracted = InlineExtractor.inline(from: rendered)
        #expect(extracted.text == "a bolder b")
        let strong = try #require(extracted.spans.first { if case .strong = $0.style { true } else { false } })
        #expect(strong.range == 2..<8)
        #expect(extracted.origins.allSatisfy { !$0.displayRange.overlaps(2..<8) })
    }

    /// An empty block's placeholder never reaches the model, before or after typing into it.
    @Test
    func leavesThePlaceholderOut() {
        let empty = BlockRenderer.inlineText(.empty, kind: .paragraph, theme: theme)
        #expect(InlineExtractor.inline(from: empty).text.isEmpty)
        let typed = NSMutableAttributedString(attributedString: empty)
        typed.append(NSAttributedString(string: "Hi"))
        #expect(InlineExtractor.inline(from: typed).text == "Hi")
    }

    /// A line break carrying a hard break's key is one; a bare U+2028, which a document's text can hold, is text.
    @Test
    func onlyMarkedLineBreaksAreHardBreaks() {
        let text = NSMutableAttributedString(string: "one\u{2028}two\u{2028}three")
        text.addAttribute(SemanticAttributes.spanKey(9), value: SpanToken(.hardBreak(.backslash)), range: NSRange(location: 3, length: 1))
        let extracted = InlineExtractor.inline(from: text)
        #expect(extracted.spans == [InlineSpan(3..<4, .hardBreak(.backslash))])
    }

    /// A footnote marker reads back as its one character, label and all, and stays one when typing beside it carries
    /// its key onto more text.
    @Test
    func aFootnoteMarkerStaysOneCharacter() throws {
        let marker = InlineSpan(3..<4, .footnoteReference(label: "a-1"))
        let content = InlineContent(text: "See\u{FFFC} here", spans: [marker])
        let rendered = NSMutableAttributedString(attributedString: BlockRenderer.inlineText(content, kind: .paragraph, theme: theme))
        #expect(InlineExtractor.inline(from: rendered) == content)
        rendered.insert(NSAttributedString(string: "x", attributes: rendered.attributes(at: 3, effectiveRange: nil)), at: 4)
        let extracted = InlineExtractor.inline(from: rendered)
        #expect(extracted.text == "See\u{FFFC}x here")
        #expect(extracted.spans == [marker])
    }

    private static func describe(_ span: InlineSpan) -> String {
        "\(span.range) \(span.style)"
    }
}
