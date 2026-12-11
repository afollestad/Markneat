import AppKit
import MarkneatEditorCore

/// A block view's layout manager (`TextBlockView`), which redraws a table row whole wherever TextKit would redraw part of
/// it, and finds the glyph under a point in one on the line under it.
///
/// TextKit 1 works out what to redraw from the bounding rect of the text laid out, which in a table row means its cell's
/// whole text block, every line of it: done for each run of lines it lays out, laying out a cell of thousands of lines
/// (a long paste into it) would take a time that grows with their square, minutes for 10,000. That rect is the cell's
/// whole height anyway, so redrawing the row whole draws no more.
nonisolated final class BlockLayoutManager: NSLayoutManager {
    /// Whether one of the searches by a point below is under way: a search AppKit makes inside it answers as AppKit's,
    /// so whichever of them calls which, none comes back round, and the outermost corrects its glyph and fraction
    /// together, once. Read and written on the main thread only.
    private var isSearching = false
    /// While a block view draws a page being printed, the page in its text container's coordinates
    /// (`TextBlockView.drawingOnlyThePrintedPage(_:)`). TextKit draws every line touching the rect it's asked to draw,
    /// whose edge is the page's, and a line drawn out of sight past the page's edge would be in that page's PDF text as
    /// well as its own page's.
    var printedPage: NSRect?

    override init() {
        super.init()
        delegate = FootnoteLineBreaks.shared
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// AppKit's glyph under `point`, unless in a table row it's off the line under the point, where it's the one found on
    /// that line (`TextBlockView.cellGlyph(at:correcting:)`). Every search by a point comes through here or the two below:
    /// a click's, a right-click's or a double-click's, a drag's or drop's, ↑ or ↓'s with or without Shift (which look for
    /// the line beside the caret's), `NSTextView.characterIndex(for:)`'s (an input method's, Look Up's, a tooltip's), and
    /// `characterIndex(for:in:fractionOfDistanceBetweenInsertionPoints:)`'s.
    override func glyphIndex(for point: NSPoint, in container: NSTextContainer) -> Int {
        guard beginSearch() else {
            return super.glyphIndex(for: point, in: container)
        }
        defer { isSearching = false }
        let found = super.glyphIndex(for: point, in: container)
        return corrected(found, at: point, in: container)?.glyph ?? found
    }

    override func glyphIndex(
        for point: NSPoint,
        in container: NSTextContainer,
        fractionOfDistanceThroughGlyph fraction: UnsafeMutablePointer<CGFloat>?
    ) -> Int {
        guard beginSearch() else {
            return super.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: fraction)
        }
        defer { isSearching = false }
        let found = super.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: fraction)
        guard let corrected = corrected(found, at: point, in: container) else {
            return found
        }
        fraction?.pointee = corrected.fraction
        return corrected.glyph
    }

    override func fractionOfDistanceThroughGlyph(for point: NSPoint, in container: NSTextContainer) -> CGFloat {
        guard beginSearch() else {
            return super.fractionOfDistanceThroughGlyph(for: point, in: container)
        }
        defer { isSearching = false }
        return corrected(super.glyphIndex(for: point, in: container), at: point, in: container)?.fraction
            ?? super.fractionOfDistanceThroughGlyph(for: point, in: container)
    }

    /// Marks a search by a point under way and returns true, unless one already is, or this isn't the main thread, where
    /// the search is AppKit's alone.
    private func beginSearch() -> Bool {
        guard Thread.isMainThread, !isSearching else {
            return false
        }
        isSearching = true
        return true
    }

    /// The glyph and fraction found on the line under `point` in a table row, where AppKit's `found` is off it; on the
    /// main thread (`beginSearch()`).
    private func corrected(_ found: Int, at point: NSPoint, in container: NSTextContainer) -> (glyph: Int, fraction: CGFloat)? {
        let view = container.textView
        return MainActor.assumeIsolated {
            (view as? TextBlockView)?.cellGlyph(at: point, correcting: found)
        }
    }

    /// Draws only the lines reaching more than half a point onto `printedPage`, while it's set: less shows nothing there.
    /// Each run of them in glyph order is drawn on its own, since a table row's glyphs run cell after cell, so lines of
    /// one cell on the page can have lines of another between them in glyph order that aren't.
    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let page = printedPage else {
            return super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        }
        var runs: [NSRange] = []
        enumerateLineFragments(forGlyphRange: glyphsToShow) { rect, _, _, glyphs, _ in
            guard min(rect.maxY, page.maxY) - max(rect.minY, page.minY) > 0.5 else {
                return
            }
            if let last = runs.last, NSMaxRange(last) == glyphs.location {
                runs[runs.count - 1] = NSUnionRange(last, glyphs)
            } else {
                runs.append(glyphs)
            }
        }
        for run in runs {
            super.drawGlyphs(forGlyphRange: NSIntersectionRange(run, glyphsToShow), at: origin)
        }
    }

    override func invalidateDisplay(forCharacterRange charRange: NSRange) {
        if !redrawsRowWhole() {
            super.invalidateDisplay(forCharacterRange: charRange)
        }
    }

    override func invalidateDisplay(forGlyphRange glyphRange: NSRange) {
        if !redrawsRowWhole() {
            super.invalidateDisplay(forGlyphRange: glyphRange)
        }
    }

    /// Marks the table row this lays out as needing to be drawn whole, returning whether it is one. A view's text is
    /// laid out only on the main thread (`TextBlockView`), but this answers no elsewhere rather than trap.
    private func redrawsRowWhole() -> Bool {
        guard Thread.isMainThread else {
            return false
        }
        let view = textContainers.first?.textView
        return MainActor.assumeIsolated {
            guard let row = view as? TextBlockView, row.tableLook != nil else {
                return false
            }
            row.setNeedsDisplay(row.bounds, avoidAdditionalLayout: true)
            return true
        }
    }
}
