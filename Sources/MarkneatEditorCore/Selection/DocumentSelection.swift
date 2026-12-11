import MarkneatKit

/// A selection the list holds itself, rather than a block's text view: one that runs across blocks, or lies in a block
/// that can't hold one (a read-only file's, a table's). The canvas has the keyboard while there is one, and draws it
/// (`SelectionOverlay`).
///
/// A selection within one editable block is that block's own (`NSTextView`'s), which keeps double-click, typing, and
/// input methods native; the list only tracks its anchor (`TextBlockView.selectionAnchor`) to extend it across blocks.
///
/// An endpoint in a block that holds no text (a divider, a table row, an empty list item) means what `DocumentEdit`
/// makes of it: a divider at either end is selected, and so is any such block a selection starts at the start of or ends
/// at the end of. `deletable` leaves out the rest, so what's highlighted is what's copied and deleted.
package struct DocumentSelection: Equatable {
    package var anchor: DocumentPosition
    package var focus: DocumentPosition

    package init(anchor: DocumentPosition, focus: DocumentPosition) {
        self.anchor = anchor
        self.focus = focus
    }

    package var start: DocumentPosition { min(anchor, focus) }
    package var end: DocumentPosition { max(anchor, focus) }
    package var isEmpty: Bool { anchor == focus }

    /// The range to copy or delete: an end at the start of a block holding no text, or one a selection takes whole or not
    /// at all (`shownWhole`: a rendered block, a block too large to show whole), leaves that block out (it ends at the end
    /// of the one before), and a start at the end of one leaves it out too, as they show. `nil` when nothing's left.
    package func deletable(in document: MarkdownDocument, shownWhole: (Leaf) -> Bool) -> (start: DocumentPosition, end: DocumentPosition)? {
        var (start, end) = (start, end)
        func excludes(_ position: DocumentPosition, atEnd: Bool) -> Bool {
            let leaf = document.leaves[position.index]
            guard !leaf.kind.holdsText || shownWhole(leaf), leaf.kind != .thematicBreak else {
                return false
            }
            let length = leaf.summary.displayLength
            return atEnd ? position.offset == 0 : position.offset >= length && length > 0
        }
        if end.index > start.index, excludes(end, atEnd: true) {
            end = DocumentPosition(index: end.index - 1, offset: document.leaves[end.index - 1].summary.displayLength)
        }
        if start.index < end.index, excludes(start, atEnd: false) {
            start = DocumentPosition(index: start.index + 1, offset: 0)
        }
        return start < end ? (start, end) : nil
    }
}

/// Whole blocks selected, by leaf (Esc, Edit ▸ Select Block): Delete, Copy, Cut, Duplicate, and Paste act on them.
package struct BlockSelection: Equatable {
    package var anchor: Int
    package var focus: Int

    package init(anchor: Int, focus: Int) {
        self.anchor = anchor
        self.focus = focus
    }

    package var range: Range<Int> { min(anchor, focus)..<(max(anchor, focus) + 1) }
}

/// A caret's line, in the canvas: where the selection highlight on that line starts or stops.
package struct CaretLine: Equatable {
    package var caretX: CGFloat
    package var top: CGFloat
    package var bottom: CGFloat

    package init(caretX: CGFloat, top: CGFloat, bottom: CGFloat) {
        self.caretX = caretX
        self.top = top
        self.bottom = bottom
    }
}

/// The highlight of a selection in the canvas: from the start's line to the column's edge, every line between edge to
/// edge (the gaps between blocks too, so it reads as one selection), and the end's line up to the end. Drawn behind the
/// blocks, as a text view draws its own.
package enum SelectionOverlay {
    package static func textRects(from start: CaretLine, to end: CaretLine, leading: CGFloat, trailing: CGFloat) -> [CGRect] {
        if abs(start.top - end.top) < 0.5 {
            return [CGRect(x: start.caretX, y: start.top, width: max(end.caretX - start.caretX, 0), height: start.bottom - start.top)]
        }
        var rects = [CGRect(x: start.caretX, y: start.top, width: max(trailing - start.caretX, 0), height: start.bottom - start.top)]
        if end.top > start.bottom {
            rects.append(CGRect(x: leading, y: start.bottom, width: trailing - leading, height: end.top - start.bottom))
        }
        if end.caretX > leading {
            rects.append(CGRect(x: leading, y: end.top, width: end.caretX - leading, height: end.bottom - end.top))
        }
        return rects.filter { $0.width > 0 && $0.height > 0 }
    }

    /// Drawn as the text system draws a selection: emphasized while the canvas has the keyboard in the key window.
    package static func textColor(isActive: Bool) -> PlatformColor {
        isActive ? .selectedTextBackgroundColor : .unemphasizedSelectedTextBackgroundColor
    }

    package static func blockColor(isActive: Bool) -> PlatformColor {
        (isActive ? PlatformColor.controlAccentColor : PlatformColor.secondaryLabelColor).withAlphaComponent(0.16)
    }
}
