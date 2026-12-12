import MarkneatKit

/// One display item's text and how it sits in its block: the source the view shows, measurement lays out, and copy and
/// print will reuse.
nonisolated package struct RenderedBlock: @unchecked Sendable {
    /// Immutable once made, which is why the type can cross to the measurer's threads.
    package let text: NSAttributedString
    package let appearance: BlockAppearance
    /// Space inside the block above its text, and below it, in points.
    package let topPadding: CGFloat
    package let bottomPadding: CGFloat
    /// Space inside the block on each side of its text, in points.
    package let sidePadding: CGFloat
    /// Whether lines wrap at the block's width. Code doesn't: its block scrolls sideways (`CodeBlockHost`).
    package var wraps = true
    /// The language the text is highlighted as (`CodeTokenizer`): a code block's, front matter's YAML, an HTML block's
    /// source.
    package var language: String?
    /// A table row's columns and role, which its text is laid out in and its grid drawn from.
    package var table: TableRowLook?

    /// Wraps code's lines too, as a page can't scroll sideways and would cut them off at its edge. A table row's are laid
    /// out in its columns, which print fits to the page (`BlockListEngine.tableLayout(ofLeaf:width:)`).
    package mutating func wrapForPaper() {
        if table == nil {
            wraps = true
        }
    }
}

/// How a block's frame is drawn behind its text.
nonisolated package enum BlockAppearance: Sendable, Equatable {
    /// Text on the page.
    case text
    /// Text on a filled panel: code and front matter. A split block's segments share one continuous panel.
    case panel
    /// A thematic break: a rule across the block, which shows no text.
    case divider
    /// A table's header or body row: its cells side by side, in a grid (`BlockRenderer+Tables.swift`).
    case tableRow
    /// A table's delimiter row, which shows nothing and takes no height: its header's look says what it said.
    case tableDelimiter
    /// Front matter shown as the header: the view draws nothing, and its slot is the header's height
    /// (`BlockListEngine+FrontMatter.swift`).
    case frontMatterHeader
}

/// Builds each display item's attributed text from the document. Paragraphs and headings show their inline styles, code
/// and front matter show on a panel, dividers as a rule, table rows as their cells in `table`'s columns, an HTML block
/// as what it renders to (`HTMLDisplay`) and a footnote as its notes, each unless it's being edited (`revealsSource`) or
/// holds what the view doesn't render; anything else shows its source as text.
///
/// Nonisolated and pure, so the off-main measurer renders exactly what the view on screen shows.
nonisolated package enum BlockRenderer {
    /// Lines per display segment of a long code, raw, HTML, or front matter block, so no one text view lays out more:
    /// the scroll benchmark showed a 2,000-line segment taking 30 to 50 ms to lay out as it scrolls in, and 400 lines a
    /// few.
    /// `MarkdownDocument.fitsHeader(_:)` keeps front matter under it, so the header never shows a segmented block.
    package static let segmentLines = 400
    /// Raw blocks smaller than this, in source bytes, are never split: they hold fewer lines than one segment does.
    package static let segmentThreshold = 16 * 1024
    /// Paragraphs and headings this large, in source bytes, show as plain text split into segments of about
    /// `paragraphSegmentLength` UTF-8 bytes: laid out whole, one would take seconds per change of width.
    package static let paragraphSegmentThreshold = MarkdownParser.largeParagraphBytes
    /// A 16 KB segment took about 10 ms to lay out as it scrolled in, putting a steady-scroll frame over 16.7 ms; 8 KB
    /// put scrolling back up (`scrollBackUp`) at its 8.3 ms p99 gate on battery.
    package static let paragraphSegmentLength = 4 * 1024
    /// What an empty block shows: a zero-width space, so its one line takes the block's font everywhere it's laid out.
    /// Without text there are no attributes, and each layout falls back to its own default font.
    package static let emptyLine = "\u{200B}"

    package static func render(
        _ leaf: Leaf,
        segment: Int,
        segments: Int,
        in document: MarkdownDocument,
        theme: EditorTheme,
        rawText: SegmentedText? = nil,
        revealsSource: Bool = false,
        images: ImageContext? = nil,
        table: TableLayout? = nil
    ) -> RenderedBlock {
        if !revealsSource, rawText == nil, let text = renderedSource(of: leaf, in: document, theme: theme, images: images) {
            return RenderedBlock(text: text, appearance: .text, topPadding: 0, bottomPadding: 0, sidePadding: 0)
        }
        switch leaf.kind {
        case .empty:
            // A container with nothing in it yet takes typing as a paragraph does.
            return RenderedBlock(
                text: inlineText(.empty, kind: .paragraph, theme: theme),
                appearance: .text,
                topPadding: 0,
                bottomPadding: 0,
                sidePadding: 0
            )
        case .paragraph, .heading:
            if let rawText {
                return plain(rawText.segment(segment), theme: theme)
            }
            guard case .inline(let content) = LeafContentReader.content(of: leaf, in: document) else {
                return raw("", panel: false, theme: theme, segment: 0, segments: 1)
            }
            return RenderedBlock(
                text: inlineText(content, kind: leaf.kind, theme: theme, images: images),
                appearance: .text,
                topPadding: 0,
                bottomPadding: 0,
                sidePadding: 0
            )
        case .code(let style):
            let source = text(of: leaf, segment: segment, rawText, in: document)
            return raw(source, panel: true, theme: theme, segment: segment, segments: segments, wraps: false, language: style.language)
        case .frontMatter:
            let source = text(of: leaf, segment: segment, rawText, in: document)
            return raw(source, panel: true, theme: theme, segment: segment, segments: segments, wraps: false, language: "yaml")
        case .htmlBlock:
            let source = text(of: leaf, segment: segment, rawText, in: document)
            return raw(source, panel: false, theme: theme, segment: segment, segments: segments, language: "html")
        case .thematicBreak:
            let line = NSAttributedString(string: emptyLine, attributes: [.font: theme.bodyFont])
            return RenderedBlock(text: line, appearance: .divider, topPadding: 0, bottomPadding: 0, sidePadding: 0)
        case .raw, .tableRow:
            // A row with no columns to show in (as copied as rich text) shows its source.
            return tableRow(leaf, in: document, layout: table, theme: theme, images: images)
                ?? raw(text(of: leaf, segment: segment, rawText, in: document), panel: false, theme: theme, segment: segment, segments: segments)
        }
    }

    /// Whether a block of `kind` may show rendered (`rendersSource(_:in:)`): HTML and footnotes. Whatever else holds
    /// that a block shows rendered asks this first, so it never shows rendered text as though it were the source.
    package static func mayRender(_ kind: LeafKind) -> Bool {
        kind == .htmlBlock || kind == .raw(.footnoteDefinition) || kind == .frontMatter
    }

    /// Whether `leaf` shows rendered rather than as its source, when it isn't being edited: HTML as what it renders to,
    /// a footnote as its notes (`shownNotes(of:in:)`), front matter as the header the list draws over it
    /// (`frontMatterHeader`).
    package static func rendersSource(_ leaf: Leaf, in document: MarkdownDocument) -> Bool {
        switch leaf.kind {
        case .htmlBlock:
            HTMLDisplay(html: rawText(of: leaf, in: document)) != nil
        case .raw(.footnoteDefinition):
            shownNotes(of: leaf, in: document) != nil
        case .frontMatter:
            document.leaves.first?.id == leaf.id && document.frontMatterFields() != nil
        default:
            false
        }
    }

    /// What front matter shown as the header shows in its own view: nothing.
    package static func frontMatterHeader(theme: EditorTheme) -> RenderedBlock {
        let text = NSAttributedString(string: emptyLine, attributes: [.font: theme.bodyFont])
        return RenderedBlock(text: text, appearance: .frontMatterHeader, topPadding: 0, bottomPadding: 0, sidePadding: 0)
    }

    /// What `leaf` shows rendered (`rendersSource(_:in:)`), or `nil` where it shows its source; front matter's header is
    /// the list's, and a copy takes its YAML.
    private static func renderedSource(
        of leaf: Leaf,
        in document: MarkdownDocument,
        theme: EditorTheme,
        images: ImageContext?
    ) -> NSAttributedString? {
        switch leaf.kind {
        case .htmlBlock:
            HTMLDisplay(html: rawText(of: leaf, in: document)).map { htmlText($0, theme: theme, images: images) }
        case .raw(.footnoteDefinition):
            shownNotes(of: leaf, in: document).map { noteText($0, theme: theme, images: images) }
        default:
            nil
        }
    }

    private static func text(of leaf: Leaf, segment: Int, _ rawText: SegmentedText?, in document: MarkdownDocument) -> String {
        rawText.map { $0.segment(segment) } ?? Self.rawText(of: leaf, in: document)
    }

    /// A segment of a paragraph too large to show whole (`paragraphSegmentThreshold`): its display text, unstyled.
    private static func plain(_ text: String, theme: EditorTheme) -> RenderedBlock {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = (theme.pointsPerEm * theme.lineSpacing).rounded()
        let attributes: [NSAttributedString.Key: Any] = [.font: theme.bodyFont, .foregroundColor: PlatformColor.labelColor, .paragraphStyle: style]
        return RenderedBlock(
            text: NSAttributedString(string: text.isEmpty ? emptyLine : text, attributes: attributes),
            appearance: .text,
            topPadding: 0,
            bottomPadding: 0,
            sidePadding: 0
        )
    }

    /// The text a raw block shows: its content without fences or container prefixes (character for character, so a
    /// caret in it is a caret in the content; a last line ending is a blank last line), or, for kinds whose content
    /// isn't text, its source line: its content written as Markdown for an edited leaf, which has none (a table row cut
    /// by a copy, or one whose footnote markers a rich-text copy numbered, would otherwise show nothing).
    package static func rawText(of leaf: Leaf, in document: MarkdownDocument) -> String {
        let content = LeafContentReader.content(of: leaf, in: document)
        if case .text(let text) = content {
            return text
        }
        guard leaf.kind != .empty else {
            return ""
        }
        guard let text = LeafContentReader.extractedText(of: leaf, in: document) else {
            return MarkdownSerializer.markdown(of: content, as: leaf.kind, references: document.references)
        }
        return text.trimmingCharacters(in: .newlines)
    }

    /// A long code, raw, HTML, or front matter leaf's text split into segments of lines, or a huge paragraph's display
    /// text split into segments of about `paragraphSegmentLength`; `nil` for a leaf that shows as one block. Only leaves
    /// past a threshold of source bytes are read, so building a large document's index stays cheap.
    package static func segmentedText(of leaf: Leaf, in document: MarkdownDocument) -> SegmentedText? {
        let isParagraph: Bool
        switch leaf.kind {
        case .code, .frontMatter, .raw, .htmlBlock:
            isParagraph = false
        case .paragraph, .heading:
            isParagraph = true
        default:
            return nil
        }
        // A moved block's text is still its source, as long; an edited one is the view's own, which stays whole.
        let range: Range<Int>
        switch leaf.body {
        case .source(let lines), .moved(let lines, _):
            range = lines
        case .edited:
            return nil
        }
        guard range.count >= (isParagraph ? paragraphSegmentThreshold : segmentThreshold) else {
            return nil
        }
        let text = isParagraph
            ? SegmentedText(LeafContentReader.displayText(of: leaf, in: document), length: paragraphSegmentLength)
            : SegmentedText(rawText(of: leaf, in: document))
        return text.segmentCount > 1 ? text : nil
    }

    private static func raw(
        _ text: String,
        panel: Bool,
        theme: EditorTheme,
        segment: Int,
        segments: Int,
        wraps: Bool = true,
        language: String? = nil
    ) -> RenderedBlock {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = (theme.pointsPerEm * EditorMetrics.codeLineSpacing).rounded()
        if !wraps {
            // Laid out in a container wider than any line (`BlockMeasurer.unwrappedWidth`), a line starting in a
            // right-to-left script would align to its far edge, out of reach.
            style.alignment = .left
            style.baseWritingDirection = .leftToRight
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: theme.codeFont,
            .foregroundColor: CodeColors.base(panel: panel),
            .paragraphStyle: style
        ]
        let padding = panel ? (theme.pointsPerEm * 0.6).rounded() : 0
        let string = NSMutableAttributedString(string: text.isEmpty ? emptyLine : text, attributes: attributes)
        if text.isEmpty {
            string.addAttribute(SemanticAttributes.placeholder, value: true, range: NSRange(location: 0, length: string.length))
        }
        CodeColors.apply(to: string, language: language, base: CodeColors.base(panel: panel))
        var block = RenderedBlock(
            text: NSAttributedString(attributedString: string),
            appearance: panel ? .panel : .text,
            topPadding: segment == 0 ? padding : 0,
            bottomPadding: segment == segments - 1 ? padding : 0,
            sidePadding: panel ? (theme.pointsPerEm * 0.8).rounded() : 0,
            wraps: wraps
        )
        block.language = language
        return block
    }
}

/// A large raw block's text, split once into the segments it shows as: the text whole, and where each segment starts,
/// rather than an array of its lines, which for a 100 MB block would cost millions of allocations before the first paint.
/// Boundaries are found from the text's start: a preview cut inside the block (`MarkdownParser.preview(of:)`) splits as
/// the whole file's does up to its last segment, so the view keeps its place as one replaces the other.
nonisolated package final class SegmentedText: Sendable {
    private let text: String
    /// Each segment's start, then the text's end.
    private let boundaries: [String.Index]
    /// Whether segments end at line breaks, which no segment shows (it'd be a blank last line).
    private let breaksLines: Bool

    package init(_ text: String) {
        var text = text
        // Read as bytes, a large block's line breaks are found in a pass over its memory.
        text.makeContiguousUTF8()
        self.text = text
        let utf8 = text.utf8
        let starts: [Int] = utf8.withContiguousStorageIfAvailable { bytes in
            var starts: [Int] = []
            var lines = 0
            for offset in bytes.indices where bytes[offset] == 10 {
                lines += 1
                if lines.isMultiple(of: BlockRenderer.segmentLines), offset + 1 < bytes.count {
                    starts.append(offset + 1)
                }
            }
            return starts
        } ?? []
        boundaries = [text.startIndex] + starts.map { utf8.index(utf8.startIndex, offsetBy: $0) } + [text.endIndex]
        breaksLines = true
    }

    /// `text` in segments of about `length` UTF-8 bytes each, each ending after a space or line break where one comes
    /// soon after (an ASCII byte otherwise), so no word or character is cut in two between views.
    package init(_ text: String, length: Int) {
        self.text = text
        var boundaries = [text.startIndex]
        let utf8 = text.utf8
        var position = utf8.startIndex
        while utf8.distance(from: position, to: utf8.endIndex) > length + length / 4 {
            let target = utf8.index(position, offsetBy: length)
            let window = utf8[target..<utf8.index(target, offsetBy: length / 4)]
            let cut = window.firstIndex { $0 == 32 || $0 == 10 }.map { utf8.index(after: $0) }
                ?? window.firstIndex { $0 < 0x80 }
                ?? target
            boundaries.append(cut)
            position = cut
        }
        boundaries.append(text.endIndex)
        self.boundaries = boundaries
        breaksLines = false
    }

    package var segmentCount: Int {
        boundaries.count - 1
    }

    /// Where segment `index` starts in the text, in UTF-16 units.
    package func utf16Offset(ofSegment index: Int) -> Int {
        text.utf16.distance(from: text.startIndex, to: boundaries[min(max(index, 0), segmentCount)])
    }

    /// Segment `index`'s lines, without the line break that ends it and starts the next; the last keeps a final line
    /// break, which is a blank last line.
    package func segment(_ index: Int) -> String {
        guard index >= 0, index < segmentCount else {
            return ""
        }
        var segment = text[boundaries[index]..<boundaries[index + 1]]
        if breaksLines, index < segmentCount - 1, segment.hasSuffix("\n") {
            segment = segment.dropLast()
        }
        return String(segment)
    }
}
