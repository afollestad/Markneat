import MarkneatKit

/// Searches by a point in a table row, which TextKit 1 makes as though the row's lines ran top to bottom in its text's order.
extension BlockTextHosting {
    /// The glyph under `point` (in the text container) in a table row, found on the line under it, where AppKit's own
    /// search found `found` off that line (`BlockLayoutManager`): TextKit 1 finds places as though a row's lines ran top to
    /// bottom in its text's order, which its cells' don't, so below the last cell's last line it finds the row's end.
    /// `nil` where `found` is on that line, or outside a table row. It runs inside that search, where a search by a point
    /// it made would answer as AppKit's own, uncorrected (`BlockLayoutManager.isSearching`), so it makes none.
    package func cellGlyph(at point: CGPoint, correcting found: Int) -> (glyph: Int, fraction: CGFloat)? {
        guard tableLook != nil, let layoutManager = blockLayoutManager, found < layoutManager.numberOfGlyphs,
              // AppKit's glyph on a line holding the point is right, found without walking the cell's lines (thousands, pasted).
              !layoutManager.lineFragmentRect(forGlyphAt: found, effectiveRange: nil).contains(point),
              let line = cellLine(at: point), !NSLocationInRange(layoutManager.characterIndexForGlyph(at: found), line) else {
            return nil
        }
        return cellGlyph(at: point, on: line)
    }

    /// The characters of the line under `point` (in the text container) in a table row: of the cell in the point's column
    /// (`column(atX:)`), the line the point is on, or else the nearest, its ending included; `nil` outside a table row.
    private func cellLine(at point: CGPoint) -> NSRange? {
        guard tableLook != nil, let layoutManager = blockLayoutManager else {
            return nil
        }
        let ranges = cellRanges
        guard !ranges.isEmpty else {
            return nil
        }
        let cell = ranges[min(column(atX: point.x + textOrigin.x), ranges.count - 1)]
        let withBreak = NSRange(location: cell.location, length: cell.length + 1)
        let glyphs = layoutManager.glyphRange(forCharacterRange: withBreak, actualCharacterRange: nil)
        var nearest: (glyphs: NSRange, distance: CGFloat)?
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, line, stop in
            // A line's top edge is its own, not the line's above.
            let distance = point.y < rect.minY ? rect.minY - point.y : point.y >= rect.maxY ? point.y - rect.maxY + 0.5 : 0
            if nearest.map({ distance < $0.distance }) ?? true {
                nearest = (NSIntersectionRange(line, glyphs), distance)
            }
            stop.pointee = ObjCBool(distance == 0)
        }
        return nearest.map { layoutManager.characterRange(forGlyphRange: $0.glyphs, actualGlyphRange: nil) }
    }

    /// The glyph under `point` (in the text container) on `line` (`cellLine(at:)`), or the nearest across it, and how far
    /// through it the point is, as AppKit gives it: from its leading edge, the right one in right-to-left text. Each
    /// character spans from where its leftmost glyph is drawn to where the next character's is, the last to the line's
    /// used end, and gives its first glyph: one drawn in several (a Devanagari syllable's marks) measured by a later one
    /// would put a place past its middle inside it. A line's ending (a hard break, the cell's) is the character only on a
    /// line that holds nothing else.
    private func cellGlyph(at point: CGPoint, on line: NSRange) -> (glyph: Int, fraction: CGFloat)? {
        guard let layoutManager = blockLayoutManager else {
            return nil
        }
        let glyphs = layoutManager.glyphRange(forCharacterRange: line, actualCharacterRange: nil)
        let text = string as NSString
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        var levels = [UInt8](repeating: 0, count: glyphs.length)
        _ = layoutManager.getGlyphs(in: glyphs, glyphs: nil, properties: nil, characterIndexes: nil, bidiLevels: &levels)
        var drawn: [Int: DrawnCharacter] = [:]
        for glyph in glyphs.location..<NSMaxRange(glyphs) {
            let character = layoutManager.characterIndexForGlyph(at: glyph)
            guard character < text.length, !(TypedText.endsLine(text.character(at: character)) && glyphs.length > 1) else {
                continue
            }
            let start = text.rangeOfComposedCharacterSequence(at: character).location
            let left = fragment.minX + layoutManager.location(forGlyphAt: glyph).x
            if drawn[start].map({ left < $0.left }) ?? true {
                drawn[start] = DrawnCharacter(
                    start: start,
                    left: left,
                    backward: levels[glyph - glyphs.location] % 2 == 1,
                    empty: Unicode.Scalar(text.character(at: start))?.properties.generalCategory == .format
                )
            }
        }
        let characters = drawn.values.sorted { $0.isDrawnBefore($1) }
        guard let under = characters.lastIndex(where: { $0.left <= point.x }) ?? (characters.isEmpty ? nil : 0) else {
            return nil
        }
        let character = characters[under]
        let right = under + 1 < characters.count
            ? characters[under + 1].left
            : layoutManager.lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil).maxX
        let across = right > character.left ? min(max((point.x - character.left) / (right - character.left), 0), 1) : 0
        return (layoutManager.glyphIndexForCharacter(at: character.start), character.backward ? 1 - across : across)
    }
}

extension TypedText {
    /// Whether `unit` ends a line of a row's text: a hard break, a cell's break (`lineBreaks`).
    static func endsLine(_ unit: unichar) -> Bool {
        Unicode.Scalar(unit).map(lineBreaks.contains) ?? false
    }
}

/// A character on a table row's line as `cellGlyph(at:on:)` finds it: a composed sequence, from where its
/// leftmost glyph is drawn, with whether its text runs right to left and whether it's drawn with no width.
private struct DrawnCharacter {
    let start: Int
    let left: CGFloat
    let backward: Bool
    /// A format character (a direction mark, a zero-width space), which takes no room.
    let empty: Bool

    /// Characters drawn at one place go so the last, which spans to the next place, is the one drawn there: one with no
    /// width first, then in the order their text runs.
    func isDrawnBefore(_ other: Self) -> Bool {
        if left != other.left {
            return left < other.left
        }
        if empty != other.empty {
            return empty
        }
        return (backward ? -start : start) < (other.backward ? -other.start : other.start)
    }
}
