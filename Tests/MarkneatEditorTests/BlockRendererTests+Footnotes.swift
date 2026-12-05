import AppKit
import CoreText
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// A footnote's marker as the view shows it: its label smaller and raised in the accent, never making its line taller,
/// measured alike wherever it renders, and copied as its source.
extension BlockRendererTests {
    /// `markdown`'s first block with a footnote marker labeled `label` put after its text, as an edit would; its own
    /// spans kept with `keepingSpans`.
    private func marking(_ markdown: String, label: String, keepingSpans: Bool = false) -> (document: MarkdownDocument, offset: Int) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let content = document.content(at: 0).asInline
        let offset = content.text.utf16.count
        let spans = (keepingSpans ? content.spans : []) + [InlineSpan(offset..<(offset + 1), .footnoteReference(label: label))]
        document.replaceContent(at: 0, with: .inline(InlineContent(text: content.text + "\u{FFFC}", spans: spans)))
        return (document, offset)
    }

    /// The rows of `bitmap`, top to bottom, holding a pixel `matches` takes.
    private static func rows(in bitmap: NSBitmapImageRep, where matches: (NSColor) -> Bool) -> [Int] {
        (0..<bitmap.pixelsHigh).filter { row in
            (0..<bitmap.pixelsWide).contains { column in
                guard let color = bitmap.colorAt(x: column, y: row)?.usingColorSpace(.sRGB), color.alphaComponent > 0.5 else {
                    return false
                }
                return matches(color)
            }
        }
    }

    /// A footnote's marker keeps its one character, drawn as its label raised, and never makes its line taller: after
    /// text, which keeps its height, or alone on its line, in body text and every heading's larger type, at every text
    /// size Settings offers, in the system font and in families whose line puts the baseline elsewhere (Helvetica,
    /// Georgia). (Families for other scripts, whose Latin text falls back to faces layout picks, are a guess: see
    /// `FootnoteCell`.)
    @Test(arguments: [FontChoice.system, .family("Helvetica"), .family("Georgia")])
    func aFootnoteMarkerShowsItsLabelRaisedWithoutChangingItsLine(_ family: FontChoice) throws {
        if case .family(let name) = family {
            try #require(NSFontManager.shared.availableFontFamilies.contains(name))
        }
        let sizes = stride(from: AppSettings.textSizeRange.lowerBound, through: AppSettings.textSizeRange.upperBound, by: 1)
        for size in sizes {
            let theme = EditorTheme(textSize: size, accent: .systemRed, bodyFont: family, headingFont: family)
            func render(_ document: MarkdownDocument) -> RenderedBlock {
                BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme)
            }
            for markdown in ["Plain line.\n"] + (1...6).map({ String(repeating: "#", count: $0) + " Heading\n" }) {
                // Digits, and an emoji, whose face is taller than the text's even unraised.
                for label in ["12", "\u{1F600}"] {
                    let plain = MarkdownParser.parse(SourceBuffer(markdown))
                    let (document, offset) = marking(markdown, label: label)
                    var alone = document
                    let marker = InlineSpan(0..<1, .footnoteReference(label: label))
                    alone.replaceContent(at: 0, with: .inline(InlineContent(text: "\u{FFFC}", spans: [marker])))
                    let (before, after) = (render(plain), render(document))
                    #expect(after.text.string == before.text.string + "\u{FFFC}")
                    let cell = try #require(FootnoteCell.at(offset, in: after.text))
                    #expect(cell.label == label)
                    // An emoji's face fills the line unraised.
                    #expect(label != "12" || cell.rise > 0, "\(family) \(size) \(markdown)")
                    let height = BlockMeasurer.measure(before, width: 400).height
                    #expect(BlockMeasurer.measure(after, width: 400).height == height, "\(family) \(size) \(markdown) \(label)")
                    #expect(BlockMeasurer.measure(render(alone), width: 400).height <= height, "alone: \(family) \(size) \(markdown) \(label)")
                }
            }
        }
    }

    /// A marker fits the faces the text beside it may be in, not only the block's font: inside or after italic text in a
    /// face whose italic rises less than its roman (Baskerville's), its line keeps its height.
    @Test(arguments: [("# *Italic heading*\n", FontChoice.family("Baskerville")), ("**Bold** and *italic*\n", .family("Baskerville"))])
    func aFootnoteMarkerFitsTheStyledTextBesideIt(_ markdown: String, _ family: FontChoice) throws {
        if case .family(let name) = family {
            try #require(NSFontManager.shared.availableFontFamilies.contains(name))
        }
        let plain = MarkdownParser.parse(SourceBuffer(markdown))
        let content = plain.content(at: 0).asInline
        let end = content.length
        let marker = InlineSpan(end..<(end + 1), .footnoteReference(label: "1"))
        // After the styled run, then inside it.
        let inside = content.spans.map { InlineSpan($0.range.upperBound == end ? $0.range.lowerBound..<(end + 1) : $0.range, $0.style) }
        let sizes = stride(from: AppSettings.textSizeRange.lowerBound, through: AppSettings.textSizeRange.upperBound, by: 1)
        for size in sizes {
            let theme = EditorTheme(textSize: size, accent: .systemRed, bodyFont: family, headingFont: family)
            func height(_ document: MarkdownDocument) -> CGFloat {
                let block = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme)
                return BlockMeasurer.measure(block, width: 600).height
            }
            for spans in [content.spans, inside] {
                var marked = plain
                marked.replaceContent(at: 0, with: .inline(InlineContent(text: content.text + "\u{FFFC}", spans: spans + [marker])))
                #expect(height(marked) == height(plain), "\(markdown) \(size) \(spans == inside ? "inside" : "after")")
            }
        }
    }

    /// A marker's cell depends on nothing a view's storage changes: text deleted or typed beside it in a block shown for
    /// typing, which isn't rendered again, leaves the line as a fresh render has it.
    @Test(arguments: [15.0, 21.0, 25.0, 30.0])
    func aMarkerMeasuresAlikeAsTextChangesBesideIt(_ size: Double) throws {
        let theme = EditorTheme(textSize: size, accent: .systemRed)
        func measured(_ markdown: String) -> CGFloat {
            let (document, _) = marking(markdown, label: "1", keepingSpans: true)
            let block = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme)
            return BlockMeasurer.measure(block, width: 400).height
        }
        let (document, offset) = marking("*italic* plain\n", label: "1", keepingSpans: true)
        let block = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme)
        let view = TextBlockView()
        _ = view.show(block, width: 400, editable: true)
        let storage = try #require(view.textStorage)
        let plain = NSRange(location: 6, length: offset - 6)
        let typed = storage.attributedSubstring(from: plain)
        storage.replaceCharacters(in: plain, with: "")
        #expect(view.layOut(width: 400).height == measured("*italic*\n"), "\(size)")
        storage.insert(typed, at: 6)
        #expect(view.layOut(width: 400).height == measured("*italic* plain\n"), "\(size)")
    }

    /// A block holding a marker beside text its font falls back for (an emoji, CJK) shows as tall as it measures, at
    /// every width: a cell measured from the faces a view's storage reads back in would wrap otherwise.
    @Test(arguments: ["😀😀😀😀😀😀\n", "日本語日本語日本語日本語\n"])
    func aShownMarkerMeasuresAsItRenders(_ markdown: String) throws {
        let (document, _) = marking(markdown, label: "1")
        let block = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme)
        for width in stride(from: 40.0, through: 260.0, by: 10) {
            let view = TextBlockView()
            #expect(view.show(block, width: width, editable: true).height == BlockMeasurer.measure(block, width: width).height, "\(width)")
        }
    }

    /// Where a line has room for a word but not the marker after it, the word comes down with its marker, in the view
    /// and for the measurer alike (`FootnoteLineBreaks`): a marker left alone on a line makes a shorter one.
    @Test
    func aMarkerWrapsWithItsWord() throws {
        let (document, offset) = marking("x aaaa.\n", label: "1")
        let block = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme)
        let cell = try #require(FootnoteCell.at(offset, in: block.text))
        let text = block.text.attributedSubstring(from: NSRange(location: 0, length: offset))
        // Room for the text and half the marker.
        let width = ceil(text.size().width) + cell.cellSize().width / 2
        let view = TextBlockView()
        let shown = view.show(block, width: width, editable: true)
        let layout = try #require(view.layoutManager)
        var starts: [Int] = []
        var bottoms: [CGFloat] = []
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { rect, _, _, glyphs, _ in
            starts.append(layout.characterIndexForGlyph(at: glyphs.location))
            bottoms.append(block.topPadding + rect.maxY)
        }
        #expect(starts == [0, 2])
        #expect(BlockMeasurer.measure(block, width: width).height == shown.height)
        #expect(BlockMeasurer.lineBottoms(of: block, width: width) == bottoms)
    }

    /// The label is drawn where its cell was laid out: its baseline `rise` above the text's, in the accent.
    @Test(arguments: [FontChoice.system, .family("Helvetica"), .family("Georgia")])
    func aFootnoteMarkerIsDrawnRaised(_ family: FontChoice) throws {
        if case .family(let name) = family {
            try #require(NSFontManager.shared.availableFontFamilies.contains(name))
        }
        let theme = EditorTheme(textSize: 24, accent: .systemRed, bodyFont: family)
        let (document, offset) = marking("12\n", label: "12")
        let block = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme)
        let cell = try #require(FootnoteCell.at(offset, in: block.text))
        #expect(cell.rise > 0)
        let view = TextBlockView()
        view.appearance = NSAppearance(named: .aqua)
        view.frame = NSRect(x: 0, y: 0, width: 200, height: view.show(block, width: 200).height)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // The lowest rows of the text's dark digits, which sit on its baseline, and of the label's red ones.
        let text = Self.rows(in: bitmap) { $0.redComponent < 0.35 && $0.greenComponent < 0.35 && $0.blueComponent < 0.35 }
        let label = Self.rows(in: bitmap) { $0.redComponent > 0.6 && $0.greenComponent < 0.45 && $0.blueComponent < 0.45 }
        let (textBottom, labelBottom) = try (#require(text.last), #require(label.last))
        let scale = CGFloat(bitmap.pixelsHigh) / view.bounds.height
        #expect(abs(CGFloat(textBottom - labelBottom) / scale - cell.rise) <= 1.5, "\(family)")
    }

    /// A label wider than the frame its line gives it (a table cell's, narrower than its row) is cut off at the frame's
    /// side, not drawn over the next cell.
    @Test
    func aMarkerIsDrawnNoWiderThanItsFrame() throws {
        let cell = FootnoteCell(label: String(repeating: "7", count: 20), font: .systemFont(ofSize: 20), color: .systemRed)
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 120, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let frame = NSRect(x: 20, y: 40, width: 60, height: cell.cellSize().height)
        cell.draw(withFrame: frame, in: nil)
        NSGraphicsContext.restoreGraphicsState()
        let columns = (0..<bitmap.pixelsWide).filter { column in
            (0..<bitmap.pixelsHigh).contains { (bitmap.colorAt(x: column, y: $0)?.alphaComponent ?? 0) > 0.5 }
        }
        #expect(columns.first.map { $0 >= 20 } == true)
        #expect(columns.last.map { $0 < 80 } == true)
    }

    /// A label's face shrinks only as far as it must: a text face whose descent or ascent rounds to nothing, which no
    /// face's can reach, leaves it at a point, neither full size nor shrinking forever (which hangs this test: a time
    /// limit can't end it), and one that fits already stays as it is.
    @Test
    func aMarkerThatCantFitStopsShrinking() {
        let emoji = CTFontCreateForString(NSFont.systemFont(ofSize: 14) as CTFont, "\u{1F600}" as CFString, CFRange(location: 0, length: 2)) as NSFont
        #expect(emoji.descender < 0)
        #expect(FootnoteCell.fitted(emoji, ascent: 10, descent: 0).pointSize == 1)
        #expect(FootnoteCell.fitted(emoji, ascent: 0, descent: -10).pointSize == 1)
        #expect(FootnoteCell.fitted(emoji, ascent: 100, descent: -100).pointSize == emoji.pointSize)
    }

    /// A label wider than its line gets a frame no wider than the line, which its drawing stops at
    /// (`aMarkerIsDrawnNoWiderThanItsFrame`).
    @Test
    func aLongMarkerFitsItsLine() throws {
        let (document, offset) = marking("Plain line.\n", label: String(repeating: "long-label-", count: 8))
        let block = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme)
        let cell = try #require(FootnoteCell.at(offset, in: block.text))
        let container = NSTextContainer(size: NSSize(width: 120, height: 1_000))
        let line = NSRect(x: 0, y: 0, width: 120, height: 20)
        let frame = cell.cellFrame(for: container, proposedLineFragment: line, glyphPosition: .zero, characterIndex: offset)
        #expect(cell.cellSize().width > 120)
        #expect(frame.width == 120 - 2 * container.lineFragmentPadding)
    }

    /// A rich-text copy writes a marker as its source, never the character standing in for it.
    @Test
    func aRichTextCopyWritesAMarkerAsItsSource() throws {
        let (document, _) = marking("See this.\n", label: "note")
        let rtf = try #require(RichTextRenderer.rtf(of: document, theme: theme))
        let copied = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        #expect(copied.string == "See this.[^note]")
    }

    /// A note shown rendered hangs past its marker: the marker at the margin, its text at a stop that fits a three-digit
    /// label, so numbered notes line up past 99, and a list it opens with at its own stop past that.
    @Test
    func aRenderedNoteHangsPastItsMarker() throws {
        let theme = EditorTheme(textSize: 14, accent: .systemRed)
        let document = MarkdownParser.parse(SourceBuffer("[^1]: - item\n[^100]: Text.\n"))
        let block = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme)
        let text = block.text.string as NSString
        #expect(text as String == "\u{FFFC}\t•\titem \u{21A9}\u{FE0E}\n\u{FFFC}\tText. \u{21A9}\u{FE0E}")
        let first = try #require(block.text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        let second = try #require(block.text.attribute(.paragraphStyle, at: text.length - 1, effectiveRange: nil) as? NSParagraphStyle)
        let hang = second.headIndent
        let listIndent = (theme.pointsPerEm * EditorMetrics.listIndent).rounded()
        #expect(hang >= listIndent)
        #expect(first.firstLineHeadIndent == 0 && second.firstLineHeadIndent == 0)
        #expect(first.headIndent == hang + listIndent)
        #expect(first.tabStops.map(\.location) == [hang, hang + listIndent])
        let source = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme, revealsSource: true)
        #expect(source.text.string == "[^1]: - item\n[^100]: Text.")
    }

    /// A note copied as rich text copies its source, label and all, until copies gather notes as exports do.
    @Test
    func aNoteCopiesAsItsSource() throws {
        let theme = EditorTheme(textSize: 14, accent: .systemRed)
        let document = MarkdownParser.parse(SourceBuffer("[^1]: A *note*.\n"))
        let rtf = try #require(RichTextRenderer.rtf(of: document, theme: theme))
        let copied = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        #expect(copied.string == "[^1]: A *note*.")
    }
}
