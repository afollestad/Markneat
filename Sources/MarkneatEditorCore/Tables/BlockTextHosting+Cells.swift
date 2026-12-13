import MarkneatKit

extension BlockTextHosting {
    /// The characters of each of a table row's cells' text, without its break.
    package var cellRanges: [NSRange] {
        guard let storage = blockStorage else {
            return []
        }
        var start = 0
        return BlockRenderer.cellEnds(in: storage).map { end in
            defer { start = end + 1 }
            return NSRange(location: start, length: end - start)
        }
    }

    /// The cell holding `location`, which a cell's end (just before its break) belongs to; `nil` outside a table row.
    package func cell(at location: Int) -> (column: Int, range: NSRange)? {
        guard tableLook != nil else {
            return nil
        }
        let ranges = cellRanges
        for (column, range) in ranges.enumerated() where location <= NSMaxRange(range) {
            return (column, range)
        }
        return ranges.last.map { (ranges.count - 1, $0) }
    }

    /// The line fragments of cell `column` (in the view), first and last.
    package func cellLines(_ column: Int) -> (first: CGRect, last: CGRect)? {
        let ranges = cellRanges
        guard ranges.indices.contains(column), let layoutManager = blockLayoutManager else {
            return nil
        }
        let range = ranges[column]
        // An empty cell's one line is its break's.
        let firstGlyph = layoutManager.glyphIndexForCharacter(at: range.location)
        let lastGlyph = layoutManager.glyphIndexForCharacter(at: NSMaxRange(range))
        let origin = textOrigin
        let first = layoutManager.lineFragmentRect(forGlyphAt: firstGlyph, effectiveRange: nil).offsetBy(dx: origin.x, dy: origin.y)
        let last = layoutManager.lineFragmentRect(forGlyphAt: lastGlyph, effectiveRange: nil).offsetBy(dx: origin.x, dy: origin.y)
        return (first, last)
    }

    /// The column under `position`, a horizontal place in the view.
    package func column(atX position: CGFloat) -> Int {
        tableLook?.layout.column(at: position - textOrigin.x) ?? 0
    }
}
