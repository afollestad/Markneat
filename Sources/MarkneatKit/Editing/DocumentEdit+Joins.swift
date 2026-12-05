import Foundation

/// Which blocks a delete across them joins (`delete(from:to:whole:)`), and what the join makes.
extension MarkdownDocument {
    /// `head` followed by `tail`, as a leaf of `kind` holds them.
    static func join(_ head: LeafContent, _ tail: LeafContent, as kind: LeafKind) -> LeafContent {
        switch kind {
        case .heading(_, .atx):
            // On one line, as Markdown ends an ATX heading at its line's end: a soft break joined in would be written as
            // the space it shows, and read back as one, unlike the model's (`InlineContent.onOneLine`).
            .inline(head.asInline.appending(tail.asInline).onOneLine)
        case .paragraph, .heading:
            .inline(head.asInline.appending(tail.asInline))
        case .code, .raw, .htmlBlock, .frontMatter:
            .text(head.asText + tail.asText)
        case .tableRow, .thematicBreak, .empty:
            head
        }
    }

    /// Whether a delete of no more than the break after leaf `index` leaves it and the next as they are: a code or other
    /// text block keeps a paragraph after it that shows links, images or footnote markers apart. The editor refuses such
    /// a delete rather than record an undo step that changes nothing.
    public func keepsNextApart(after index: Int) -> Bool {
        guard index >= 0, index + 1 < leaves.count else {
            return false
        }
        let (kind, next) = (leaves[index].kind, leaves[index + 1].kind)
        return kind.holdsText && next.holdsText && Self.keepsApart(kind, from: next, tail: content(at: index + 1))
    }

    /// Whether a block of `kind` keeps the rest of one of `endKind` (`tail`) apart rather than join it: a code or other
    /// text block takes it in as its display text, which a link's address, an image or a footnote marker isn't part of,
    /// so those keep the two apart, as Backspace keeps them.
    static func keepsApart(_ kind: LeafKind, from endKind: LeafKind, tail: LeafContent) -> Bool {
        !kind.holdsInlineText && endKind.holdsInlineText && tail.showsMoreThanItsText
    }

    /// The leaf at `start` made `head` followed by `tail`, the leaves after it through `end` removed. Returns where the
    /// two meet. `head` and `tail` were read while the notes among those leaves were defined: their markers for one
    /// that went are written back as the text they now read as, and the meeting place is past what `head`'s went back
    /// to, not inside it, where the next key would split a `[^1]`.
    mutating func joining(_ head: LeafContent, _ tail: LeafContent, from start: Int, through end: Int) -> DocumentPosition {
        let before = references
        let joined = Self.join(head, tail, as: leaves[start].kind)
        removeLeaves((start + 1)..<(end + 1))
        replaceContent(at: start, with: joined)
        followFootnotes(from: before)
        let joint = DocumentPosition(index: start, offset: head.length)
        // A marker's text is longer than the marker, so most joins, turning none back, stop here.
        guard leaves[start].summary.displayLength != joined.length else {
            return joint
        }
        return position(of: joint, relinkedFrom: Array(PlainTextProjection.text(of: joined).utf16))
    }

    /// A delete from inside an HTML block's source, at `start`, to `end` in a later text block: what's left of the HTML,
    /// with the rest of the other block (joined, in the HTML's containers, as any join is) or kept apart from it
    /// (`apart`, a paragraph showing links, in the same containers), may no longer read as HTML (`<!-- note -->` cut to
    /// `<!`), and then the file would read it as a paragraph the rest runs on in. The two become that paragraph, the
    /// HTML's text taken as text and the rest keeping its links. Returns where the caret goes, or `nil` where the HTML
    /// still reads as HTML, or it's kept apart from a block in other containers (`literalizingCutHTML`).
    mutating func joiningCutHTML(
        from start: DocumentPosition,
        to end: DocumentPosition,
        head: LeafContent,
        tail: LeafContent,
        apart: Bool
    ) -> DocumentPosition? {
        guard leaves[start.index].kind == .htmlBlock, head.length < content(at: start.index).length,
              !apart || leaves[start.index].containers == leaves[end.index].containers,
              !Self.readsAsHTMLBlock(apart ? head.asText : head.asText + tail.asText) else {
            return nil
        }
        removeLeaves((start.index + 1)..<(end.index + 1))
        literalizing(at: start.index, as: InlineContent(text: head.asText).appending(tail.asInline))
        return DocumentPosition(index: start.index, offset: head.length)
    }

    /// What's left of an HTML block at `index`, `head`, a delete from inside its source kept apart from a block in other
    /// containers (an item or quote, whose marker would part them anyway): where it no longer reads as HTML, it's a
    /// paragraph of that text, as the file would read it, the other block staying where it is. `length` is the HTML's
    /// before the cut. (Nothing left of it, it went already.)
    mutating func literalizingCutHTML(at index: Int, head: LeafContent, cutFrom length: Int) {
        guard leaves[index].kind == .htmlBlock, head.length < length, !Self.readsAsHTMLBlock(head.asText) else {
            return
        }
        literalizing(at: index, as: InlineContent(text: head.asText))
    }

    /// The leaf at `index` made a paragraph holding `text`, its separator checked again: HTML can follow a paragraph's
    /// line with no blank line between, where a paragraph would run on in it.
    private mutating func literalizing(at index: Int, as text: InlineContent) {
        setKind(at: index, .paragraph)
        // As `changeKind` does: the HTML's lines' prefixes aren't the paragraph's.
        replaceContent(at: index, with: .inline(text), keepingPrefixes: false)
        separatorMayChange(at: index)
    }

    /// Whether `text`, read alone, is one HTML block.
    private static func readsAsHTMLBlock(_ text: String) -> Bool {
        let read = MarkdownParser.parse(SourceBuffer(text + "\n")).leaves
        return read.count == 1 && read.first?.kind == .htmlBlock
    }
}

private extension LeafContent {
    /// Whether the content shows a link, an image or a footnote marker, which the plain text a code block takes in
    /// can't hold.
    var showsMoreThanItsText: Bool {
        guard case .inline(let inline) = self else {
            return false
        }
        return inline.spans.contains { span in
            switch span.style {
            case .link, .image, .footnoteReference:
                true
            default:
                false
            }
        }
    }
}
