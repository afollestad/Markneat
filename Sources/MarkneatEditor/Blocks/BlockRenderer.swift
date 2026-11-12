import AppKit
import MarkneatKit

/// One display item's text and how it sits in its block: the source the view shows, measurement lays out, and copy and
/// print will reuse.
nonisolated struct RenderedBlock: @unchecked Sendable {
    /// Immutable once made, which is why the type can cross to the measurer's threads.
    let text: NSAttributedString
    let appearance: BlockAppearance
    /// Space inside the block above its text, and below it, in points.
    let topPadding: CGFloat
    let bottomPadding: CGFloat
    /// Space inside the block on each side of its text, in points.
    let sidePadding: CGFloat
}

/// How a block's frame is drawn behind its text.
nonisolated enum BlockAppearance: Sendable, Equatable {
    /// Text on the page.
    case text
    /// Text on a filled panel: code and front matter. A split block's segments share one continuous panel.
    case panel
}

/// Builds each display item's attributed text from the document. Paragraphs and headings show their inline styles;
/// every other kind shows its text as a raw block until its own view arrives.
///
/// Nonisolated and pure, so the off-main measurer renders exactly what the view on screen shows.
nonisolated enum BlockRenderer {
    /// Lines per display segment of a long code, raw, HTML, or front matter block, so no one text view lays out more:
    /// the scroll benchmark showed a 2,000-line segment taking 30 to 50 ms to lay out as it scrolls in, and 400 lines a
    /// few.
    static let segmentLines = 400
    /// Raw blocks smaller than this, in source bytes, are never split: they hold fewer lines than one segment does.
    static let segmentThreshold = 16 * 1024
    /// What an empty block shows: a zero-width space, so its one line takes the block's font everywhere it's laid out.
    /// Without text there are no attributes, and each layout falls back to its own default font.
    static let emptyLine = "\u{200B}"

    static func render(
        _ leaf: Leaf,
        segment: Int,
        segments: Int,
        in document: MarkdownDocument,
        theme: EditorTheme,
        rawText: SegmentedText? = nil
    ) -> RenderedBlock {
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
            guard case .inline(let content) = LeafContentReader.content(of: leaf, in: document) else {
                return raw("", panel: false, theme: theme, segment: 0, segments: 1)
            }
            return RenderedBlock(
                text: inlineText(content, kind: leaf.kind, theme: theme),
                appearance: .text,
                topPadding: 0,
                bottomPadding: 0,
                sidePadding: 0
            )
        case .code, .frontMatter:
            let text = rawText.map { $0.segment(segment) } ?? Self.rawText(of: leaf, in: document)
            return raw(text, panel: true, theme: theme, segment: segment, segments: segments)
        case .raw, .htmlBlock, .tableRow, .thematicBreak:
            let text = rawText.map { $0.segment(segment) } ?? Self.rawText(of: leaf, in: document)
            return raw(text, panel: false, theme: theme, segment: segment, segments: segments)
        }
    }

    /// The text a raw block shows: its content without fences or container prefixes (character for character, so a
    /// caret in it is a caret in the content; a last line ending is a blank last line), or, for kinds whose content
    /// isn't text, its source line.
    static func rawText(of leaf: Leaf, in document: MarkdownDocument) -> String {
        if case .text(let text) = LeafContentReader.content(of: leaf, in: document) {
            return text
        }
        guard leaf.kind != .empty else {
            return ""
        }
        let text = LeafContentReader.extractedText(of: leaf, in: document) ?? ""
        return text.trimmingCharacters(in: .newlines)
    }

    /// A long code, raw, HTML, or front matter leaf's text split into segments, or `nil` for a leaf that shows as one
    /// block. Only leaves past `segmentThreshold` source bytes are read, so building a large document's index stays cheap.
    static func segmentedText(of leaf: Leaf, in document: MarkdownDocument) -> SegmentedText? {
        switch leaf.kind {
        case .code, .frontMatter, .raw, .htmlBlock:
            break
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
        guard range.count >= segmentThreshold else {
            return nil
        }
        let text = SegmentedText(rawText(of: leaf, in: document))
        return text.segmentCount > 1 ? text : nil
    }

    private static func raw(_ text: String, panel: Bool, theme: EditorTheme, segment: Int, segments: Int) -> RenderedBlock {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = (theme.pointsPerEm * 0.2).rounded()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: theme.codeFont,
            .foregroundColor: panel ? NSColor.labelColor : NSColor.secondaryLabelColor,
            .paragraphStyle: style
        ]
        let padding = panel ? (theme.pointsPerEm * 0.6).rounded() : 0
        let string = NSMutableAttributedString(string: text.isEmpty ? emptyLine : text, attributes: attributes)
        if text.isEmpty {
            string.addAttribute(SemanticAttributes.placeholder, value: true, range: NSRange(location: 0, length: string.length))
        }
        return RenderedBlock(
            text: NSAttributedString(attributedString: string),
            appearance: panel ? .panel : .text,
            topPadding: segment == 0 ? padding : 0,
            bottomPadding: segment == segments - 1 ? padding : 0,
            sidePadding: panel ? (theme.pointsPerEm * 0.8).rounded() : 0
        )
    }
}

/// A large raw block's text, split once into the segments it shows as: the text whole, and where each segment starts,
/// rather than an array of its lines, which for a 100 MB block would cost millions of allocations before the first paint.
nonisolated final class SegmentedText: Sendable {
    private let text: String
    /// Each segment's start, then the text's end.
    private let boundaries: [String.Index]

    init(_ text: String) {
        self.text = text
        var boundaries = [text.startIndex]
        var lines = 0
        let utf8 = text.utf8
        var position = utf8.startIndex
        while let newline = utf8[position...].firstIndex(of: 10) {
            position = utf8.index(after: newline)
            lines += 1
            if lines.isMultiple(of: BlockRenderer.segmentLines), position < utf8.endIndex {
                boundaries.append(position)
            }
        }
        boundaries.append(text.endIndex)
        self.boundaries = boundaries
    }

    var segmentCount: Int {
        boundaries.count - 1
    }

    /// Segment `index`'s lines, without the line break that ends it and starts the next; the last keeps a final line
    /// break, which is a blank last line.
    func segment(_ index: Int) -> String {
        guard index >= 0, index < segmentCount else {
            return ""
        }
        var segment = text[boundaries[index]..<boundaries[index + 1]]
        if index < segmentCount - 1, segment.hasSuffix("\n") {
            segment = segment.dropLast()
        }
        return String(segment)
    }
}
