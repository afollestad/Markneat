import AppKit

extension NSTextView {
    /// The character under `event`'s point, when the point is on one (not past a line's end): a block's, or source
    /// mode's.
    func characterIndex(under event: NSEvent) -> Int? {
        characterIndex(at: convert(event.locationInWindow, from: nil))
    }

    /// The character drawn at `point`, in the view.
    func characterIndex(at point: NSPoint) -> Int? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else {
            return nil
        }
        var point = point
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer, fractionOfDistanceThroughGlyph: nil)
        // Not `numberOfGlyphs`, which would generate a whole long source file's glyphs.
        guard layoutManager.isValidGlyphIndex(glyph),
              layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(point) else {
            return nil
        }
        return layoutManager.characterIndexForGlyph(at: glyph)
    }
}
