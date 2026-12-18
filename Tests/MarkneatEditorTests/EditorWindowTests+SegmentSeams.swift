import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Where one segment of a block too large to show whole meets the next, which should read as any other two lines of it.
extension EditorWindowTests {
    /// `view`'s line fragments in the list's canvas, and where each starts in the view's text.
    private static func lines(of view: TextBlockView) throws -> [(rect: CGRect, start: Int)] {
        let layoutManager = try #require(view.layoutManager)
        let origin = CGPoint(x: view.frameInList.minX + view.textContainerOrigin.x, y: view.frameInList.minY + view.textContainerOrigin.y)
        var lines: [(rect: CGRect, start: Int)] = []
        layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { rect, _, _, glyphs, _ in
            lines.append((rect.offsetBy(dx: origin.x, dy: origin.y), layoutManager.characterIndexForGlyph(at: glyphs.location)))
        }
        return lines
    }

    /// Leaf 0's block, `paragraph` or code, in a window tall enough to show its first two segments, and their views.
    private static func seam(paragraph: Bool) throws -> (editing: Editing, segments: [TextBlockView]) {
        let editing = Editing(Self.segmented(paragraph: paragraph), height: 9_000)
        let first = editing.list.engine.index.firstItem(ofLeaf: 0)
        let upper = try #require(editing.list.engine.mounted[first]?.view.textBlock)
        let lower = try #require(editing.list.engine.mounted[first + 1]?.view.textBlock)
        return (editing, [upper, lower])
    }

    @Test(arguments: [false, true])
    func segmentsMeetAtTheirBlocksLinePitch(paragraph: Bool) throws {
        let (editing, views) = try Self.seam(paragraph: paragraph)
        defer { editing.close() }
        let upperTops = try Self.lines(of: views[0]).map(\.rect.minY)
        let lowerTops = try Self.lines(of: views[1]).map(\.rect.minY)
        try #require(upperTops.count > 2 && !lowerTops.isEmpty)
        let pitch = upperTops[1] - upperTops[0]
        let seam = lowerTops[0] - upperTops[upperTops.count - 1]
        #expect(abs(seam - pitch) < 0.5, "seam \(seam), lines \(pitch)")
        // A code panel's background shows through any space between its segments' views.
        #expect(views[1].frameInList.minY == views[0].frameInList.maxY)
    }

    @Test
    func aParagraphsSegmentEndsOnAFullLine() throws {
        let (editing, views) = try Self.seam(paragraph: true)
        defer { editing.close() }
        let layoutManager = try #require(views[0].layoutManager)
        var widths: [CGFloat] = []
        layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { _, used, _, _, _ in
            widths.append(used.width)
        }
        let width = try #require(views[0].textContainer).size.width
        let last = try #require(widths.last)
        #expect(last / width >= 0.8, "last line \(last) of \(width)")
    }

    @Test(arguments: [false, true])
    func aClickBetweenSegmentsLandsUnderThePointer(paragraph: Bool) throws {
        let (editing, views) = try Self.seam(paragraph: paragraph)
        defer { editing.close() }
        let upper = views[0]
        let segments = try #require(editing.list.engine.segmented[editing.document.leaves[0].id])
        let upperLines = try Self.lines(of: upper)
        try #require(upperLines.count > 1)
        let upperLast = upperLines[upperLines.count - 1]
        let spacing = try #require(upper.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle).lineSpacing
        try #require(spacing > 2)
        // In the spacing below the last line's glyphs, a point above where the next segment starts.
        let pitch = upperLines[1].rect.minY - upperLines[0].rect.minY
        let point = CGPoint(x: upperLast.rect.minX + 10, y: upperLast.rect.minY + pitch - 1)
        let offset = try #require(editing.list.engine.position(at: point)).offset
        // A character or two into the last line above, as a click in the spacing below any line lands.
        let lineStart = segments.utf16Offset(ofSegment: 0) + upperLast.start
        #expect((lineStart + 1)...(lineStart + 2) ~= offset, "landed at \(offset), the line starts at \(lineStart)")
    }
}
