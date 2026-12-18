import AppKit
import CoreText
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// What each block renders as: its text and the presentation its Markdown asked for.
@MainActor
struct BlockRendererTests {
    let theme = EditorTheme(textSize: 15, accent: .systemRed)

    private func render(_ markdown: String, leaf position: Int = 0) -> NSAttributedString {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        let leaf = document.leaves[position]
        return BlockRenderer.render(leaf, segment: 0, segments: 1, in: document, theme: theme).text
    }

    private func traits(_ text: NSAttributedString, at index: Int) -> NSFontDescriptor.SymbolicTraits {
        (text.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?.fontDescriptor.symbolicTraits ?? []
    }

    private nonisolated static let terminalFont = "/System/Applications/Utilities/Terminal.app/Contents/Resources/Fonts/SFMono-Terminal.ttf"

    /// Whether the font at `path` is there to install, and its `family` isn't installed already.
    private nonisolated static func canInstall(_ path: String, family: String) -> Bool {
        // CoreText's list, safe off the main thread, where test traits are read.
        FileManager.default.fileExists(atPath: path) && !(CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).contains(family)
    }

    private func slant(_ text: NSAttributedString, at index: Int) -> Double {
        (text.attribute(.obliqueness, at: index, effectiveRange: nil) as? NSNumber)?.doubleValue ?? 0
    }

    /// A rich-text copy leaves out link definitions, which no renderer shows, but not one an edit left reading as a
    /// paragraph (a title half typed), which the file shows as one.
    @Test
    func aRichTextCopyShowsADefinitionLeftUnfinished() throws {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[foo]: /url \"title\"\n"))
        func copied() throws -> String {
            let rtf = try #require(RichTextRenderer.rtf(of: document, theme: theme))
            return try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string
        }
        #expect(try copied() == "Intro.")
        document.replaceContent(at: 1, with: .text("[foo]: /url \"ti"))
        #expect(try copied() == "Intro.\n[foo]: /url \"ti")
    }

    @Test
    func paragraphShowsItsInlineStylesWithoutTheirSyntax() {
        let text = render("**bold** *italic* ***both*** `code` ~~gone~~ [link](https://example.com)\n")
        #expect(text.string == "bold italic both code gone link")
        #expect(traits(text, at: 0).contains(.bold))
        #expect(traits(text, at: 5).contains(.italic))
        #expect(traits(text, at: 12).isSuperset(of: [.bold, .italic]))
        #expect(traits(text, at: 17).contains(.monoSpace))
        #expect(text.attribute(.strikethroughStyle, at: 22, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)
        #expect(text.attribute(.foregroundColor, at: 27, effectiveRange: nil) as? NSColor == .systemRed)
        #expect(!traits(text, at: 4).contains(.bold))
    }

    @Test
    func headingTakesItsLevelsSize() {
        let first = render("# Big\n")
        let third = render("### Smaller\n")
        let firstSize = (first.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
        let thirdSize = (third.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
        #expect(first.string == "Big")
        #expect(firstSize > thirdSize)
        #expect(thirdSize > theme.textSize)
    }

    /// A hard break is a line break in the text, and an image keeps its one character, drawn as its description until
    /// images render, so offsets in the view are offsets in the model.
    @Test
    func breaksAndImages() {
        let text = render("one\\\ntwo ![a garden](garden.png)\n")
        #expect(text.string == "one\u{2028}two \u{FFFC}")
        #expect(text.attribute(.attachment, at: 8, effectiveRange: nil) is NSTextAttachment)
    }

    /// Code keeps its text exactly, without fences, on a panel.
    @Test
    func codeShowsAsAPanelOfItsText() {
        let document = MarkdownParser.parse(SourceBuffer("```swift\nlet a = 1\n  let b = 2\n```\n"))
        let block = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme)
        #expect(block.text.string == "let a = 1\n  let b = 2")
        #expect(block.appearance == .panel)
        #expect(block.topPadding > 0 && block.bottomPadding > 0)
        #expect((block.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.isFixedPitch == true)
    }

    /// Rendered HTML runs the way its `dir` says, whatever its first letter (a right-to-left sentence opening with a
    /// Latin name), on the side that direction gives it; without `dir`, the way its first letter's script runs.
    @Test(arguments: [
        ("<p dir=\"rtl\">React یک کتابخانه است.</p>\n", NSWritingDirection.rightToLeft, NSTextAlignment.right),
        ("<p dir=\"ltr\">שלום</p>\n", .leftToRight, .natural),
        ("<p align=\"center\">שלום</p>\n", .natural, .center)
    ])
    func renderedHTMLRunsAsItsDirSays(html: String, direction: NSWritingDirection, alignment: NSTextAlignment) throws {
        let text = render(html)
        let style = try #require(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(style.baseWritingDirection == direction)
        #expect(style.alignment == alignment)
    }

    /// A rendered list's text starts at its indent, from whichever side it runs: in a right-to-left list
    /// (`<ul dir="rtl">`) as in a left-to-right one. A left-aligned tab stop after the marker took no width in a
    /// right-to-left paragraph, leaving the marker against the text.
    @Test(arguments: [false, true])
    func aRenderedListsTextStartsAtItsIndent(rightToLeft: Bool) throws {
        let text = render(rightToLeft ? "<ul dir=\"rtl\">\n<li>שלום עולם</li>\n</ul>\n" : "<ul>\n<li>Hello world</li>\n</ul>\n")
        #expect(text.string.hasPrefix("•\t"))
        let indent = try #require(text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle).headIndent
        #expect(indent > 10)
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 400, height: 10_000))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        // The tab runs from the marker to where the text starts.
        let tab = layout.boundingRect(forGlyphRange: NSRange(location: 1, length: 1), in: container)
        let start = rightToLeft ? container.size.width - tab.minX : tab.maxX
        #expect(abs(start - indent) < 0.5, "the tab at \(tab), the indent \(indent)")
    }

    /// An empty block still has a line in the block's font, wherever it's laid out.
    @Test
    func emptyBlockHasOneLine() {
        let document = MarkdownParser.parse(SourceBuffer("- \n"))
        let block = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme)
        #expect(block.text.string == BlockRenderer.emptyLine)
        #expect(block.text.attribute(.font, at: 0, effectiveRange: nil) != nil)
    }

    /// A long code block shows as segments of `segmentLines` lines each, sharing one leaf.
    @Test
    func longCodeBlockSplitsIntoSegments() throws {
        let lines = BlockRenderer.segmentLines * 2 + 10
        let body = (0..<lines).map { "line \($0) of the long block, padded out to be long enough" }.joined(separator: "\n")
        let document = MarkdownParser.parse(SourceBuffer("Before\n\n```\n\(body)\n```\n"))
        let built = BlockEstimator.build(document, pointsPerEm: 15, width: 600)
        let text = try #require(built.segmented[document.leaves[1].id])
        #expect(text.segmentCount == 3)
        #expect(built.index.count == 4)
        #expect(built.index.leafCount == 2)
        #expect([0, 1, 2, 3].map(built.index.leaf(ofItem:)) == [0, 1, 1, 1])
        let last = BlockRenderer.render(document.leaves[1], segment: 2, segments: 3, in: document, theme: theme, rawText: text)
        #expect(last.text.string.split(separator: "\n").count == 10)
        #expect(last.topPadding == 0 && last.bottomPadding > 0)
    }

    @Test(arguments: [false, true])
    func eachSegmentButTheLastSpacesAndBalancesItsLines(paragraph: Bool) throws {
        let document = MarkdownParser.parse(SourceBuffer(EditorWindowTests.segmented(paragraph: paragraph)))
        let text = try #require(BlockRenderer.segmentedText(of: document.leaves[0], in: document))
        let segments = text.segmentCount
        let blocks = (0..<segments).map {
            BlockRenderer.render(document.leaves[0], segment: $0, segments: segments, in: document, theme: theme, rawText: text)
        }
        #expect(blocks.map(\.spacesLastLine) == Array(repeating: true, count: segments - 1) + [false])
        // A code segment ends at a line break, so has no short last line to balance away.
        #expect(blocks.map(\.balancesLines) == Array(repeating: paragraph, count: segments - 1) + [false])
    }

    @Test
    func aCodeSegmentEndingOnABlankLineMeasuresAsOneEndingOnText() throws {
        let heights = try ["line 399", ""].map { last in
            let lines = (0..<2_000).map { $0 == 399 ? last : "line \($0)" }
            let document = MarkdownParser.parse(SourceBuffer("```\n" + lines.joined(separator: "\n") + "\n```\n"))
            let text = try #require(BlockRenderer.segmentedText(of: document.leaves[0], in: document))
            let block = BlockRenderer.render(document.leaves[0], segment: 0, segments: text.segmentCount, in: document, theme: theme, rawText: text)
            return BlockMeasurer.measure(block, width: 600).height
        }
        #expect(heights[0] == heights[1])
    }

    /// Settings' fonts reach every role: New York for body text keeps its bold, headings and code keep theirs, and a
    /// family this Mac doesn't have (chosen on another) falls back to the system's rather than another family.
    @Test
    func themeFontsApplyAndFallBack() {
        let document = MarkdownParser.parse(SourceBuffer("Serif **bold** `code`\n\n# Title\n"))
        let serif = EditorTheme(bodyFont: .newYork, headingFont: .family("Nope Sans 404"), codeFont: .family("Nope Mono 404"))
        let body = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: serif).text
        let heading = BlockRenderer.render(document.leaves[1], segment: 0, segments: 1, in: document, theme: serif).text
        let systemFamily = NSFont.systemFont(ofSize: 15).familyName
        #expect((body.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName != systemFamily)
        #expect(traits(body, at: 6).contains(.bold))
        #expect(traits(body, at: 11).contains(.monoSpace))
        #expect((heading.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName == systemFamily)
        #expect(traits(heading, at: 0).contains(.bold))
    }

    /// Futura, which macOS ships, has a bold face but no bold italic: `***both***` shows bold, slanted as browsers slant
    /// a face a family lacks, rather than plain.
    @Test
    func boldItalicFallsBackToBoldInAFamilyWithoutIt() {
        let document = MarkdownParser.parse(SourceBuffer("***both*** *just*\n"))
        let futura = EditorTheme(bodyFont: .family("Futura"))
        let text = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: futura).text
        #expect((text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName == "Futura")
        #expect(traits(text, at: 0).contains(.bold))
        #expect(slant(text, at: 0) > 0)
        // Futura has a medium italic, which needs no slant.
        #expect(traits(text, at: 6).contains(.italic))
        #expect(slant(text, at: 6) == 0)
    }

    /// A family with an italic but no bold (PT Serif Caption, which macOS ships) shows `***both***` in its real italic,
    /// not its regular face slanted.
    @Test
    func boldItalicInAFamilyWithoutBoldIsItsItalic() throws {
        try #require(NSFontManager.shared.availableFontFamilies.contains("PT Serif Caption"))
        let document = MarkdownParser.parse(SourceBuffer("***both***\n"))
        let theme = EditorTheme(bodyFont: .family("PT Serif Caption"))
        let text = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme).text
        #expect(traits(text, at: 0).contains(.italic))
        #expect(slant(text, at: 0) == 0)
    }

    /// Emphasis in a heading in a family without its bold italic (Didot, Futura) keeps the heading's weight and slants,
    /// rather than showing upright and so not at all.
    @Test(arguments: ["Didot", "Futura"])
    func emphasisInAHeadingKeepsItsWeightAndSlants(_ family: String) {
        let document = MarkdownParser.parse(SourceBuffer("# Big *word*\n"))
        let theme = EditorTheme(headingFont: .family(family))
        let text = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme).text
        #expect((text.attribute(.font, at: 5, effectiveRange: nil) as? NSFont)?.familyName == family)
        #expect(traits(text, at: 5).contains(.bold))
        #expect(slant(text, at: 5) > 0)
        #expect(slant(text, at: 0) == 0)
    }

    /// Emphasis in a level 3–6 heading, whose semibold lands on a face not marked bold (Helvetica Neue's and Avenir's
    /// Medium), takes that face's own italic, as heavy as the heading, not the regular italic, lighter than it.
    @Test(arguments: ["Helvetica Neue", "Avenir"])
    func emphasisInASemiboldHeadingKeepsItsWeight(_ family: String) throws {
        let document = MarkdownParser.parse(SourceBuffer("### Big *word*\n"))
        let theme = EditorTheme(headingFont: .family(family))
        let text = BlockRenderer.render(document.leaves[0], segment: 0, segments: 1, in: document, theme: theme).text
        func weight(at index: Int) throws -> Double {
            let font = try #require(text.attribute(.font, at: index, effectiveRange: nil) as? NSFont)
            let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
            return try #require((traits?[.weight] as? NSNumber)?.doubleValue)
        }
        #expect(!traits(text, at: 0).contains(.bold))
        #expect(traits(text, at: 5).contains(.italic))
        #expect(slant(text, at: 5) == 0)
        #expect(try weight(at: 5) == weight(at: 0))
    }

    /// A family installed while the app runs resolves in a theme built afterwards, which differs from one built before
    /// though the settings are the same, and lays text out otherwise, so the view shows it and measures again.
    @Test(.enabled(if: Self.canInstall(terminalFont, family: "SF Mono Terminal"), "installed on this Mac, or not shipped"))
    func aThemeBuiltAfterAFamilyIsInstalledDiffers() throws {
        // Terminal's own font, which macOS ships but doesn't install; registered for this process only.
        let url = URL(fileURLWithPath: Self.terminalFont)
        let before = EditorTheme(codeFont: .family("SF Mono Terminal"))
        #expect(before.codeFont.familyName != "SF Mono Terminal")
        try #require(CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil))
        defer { CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil) }
        let after = EditorTheme(codeFont: .family("SF Mono Terminal"))
        #expect(after.codeFont.familyName == "SF Mono Terminal")
        #expect(after != before)
        #expect(!after.laysOutLike(before))
        #expect(after == EditorTheme(codeFont: .family("SF Mono Terminal")))
        #expect(EditorTheme(textSize: 20).laysOutLike(EditorTheme()))
    }

    /// `BlockMeasurer`'s private TextKit stack and a view on screen measure a block the same, so heights measured off the
    /// main actor never disagree with what's shown: code of several lines, which doesn't wrap, counts as one first line
    /// both ways.
    @Test
    func measurerAgreesWithTheViewOnScreen() {
        let markdown = """
        A paragraph long enough to wrap across a few lines at this width, with **bold**, *italic*, and `code` in it.

        # Heading

        ```
        code
        more code
        ```

        - \n
        """
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        let segmented = MarkdownParser.parse(SourceBuffer(EditorWindowTests.segmentedParagraph))
        let segments = BlockRenderer.segmentedText(of: segmented.leaves[0], in: segmented)
        // A paragraph's segment, whose lines are balanced.
        let segment = BlockRenderer.render(segmented.leaves[0], segment: 0, segments: 2, in: segmented, theme: theme, rawText: segments)
        let view = TextBlockView()
        for block in document.leaves.map({ BlockRenderer.render($0, segment: 0, segments: 1, in: document, theme: theme) }) + [segment] {
            for width in [180.0, 420.0] {
                let onScreen = view.show(block, width: width)
                let offMain = BlockMeasurer.measure(block, width: width)
                #expect(onScreen.height == offMain.height)
                #expect(onScreen.firstLine == offMain.firstLine)
                #expect(onScreen.height > 0)
                if !block.wraps {
                    #expect(offMain.firstLine == offMain.height)
                }
            }
        }
    }
}
