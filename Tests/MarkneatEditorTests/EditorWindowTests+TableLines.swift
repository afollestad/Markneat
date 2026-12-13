import AppKit
import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor

/// A table row's lines, which TextKit 1 finds as though they ran top to bottom in its text's order, which its cells'
/// don't: presses, ↑ and ↓, and Shift with them land on the line under the point or beside the caret's, below the last
/// cell's last line too (`BlockLayoutManager`).
extension EditorWindowTests {
    /// A click on a wrapped cell's later lines (beside a cell after it, which AppKit's own search misses) puts the caret
    /// there, and on a link there shows its card; ↑ and ↓ go through the lines, keeping the caret's horizontal place,
    /// from the end of a wrapped line too; off the cell's last line, ↓ goes to the cell below, and ↑ from there to the
    /// wrapped cell's last line.
    @Test
    func upAndDownGoThroughAWrappedCellsLines() throws {
        let long = (0..<40).map { "word\($0)" }.joined(separator: " ")
        let editing = Editing("| \(long) [site](https://a.example) | b |\n| - | - |\n| c | d |\n")
        defer { editing.close() }
        for offset in [60, 200] {
            try editing.clickText(0, offset)
            #expect(editing.caret == DocumentPosition(index: 0, offset: offset))
        }
        try editing.clickText(0, long.utf16.count + 2)
        #expect(editing.list.engine.linkCard?.existing?.destination == "https://a.example")
        editing.list.engine.closeLinkCard()
        editing.place(0, 0)
        let view = try #require(editing.focused)
        let layoutManager = try #require(view.layoutManager)
        let lines = Self.lineRanges(in: view, upTo: view.cellRanges[0])
        #expect(lines.count > 2)
        view.setSelectedRange(NSRange(location: 5, length: 0))
        let caretX = layoutManager.location(forGlyphAt: layoutManager.glyphIndexForCharacter(at: 5)).x
        editing.press(#selector(NSResponder.moveDown(_:)))
        let below = try #require(editing.focused?.selectedRange().location)
        #expect(NSLocationInRange(below, lines[1]))
        #expect(abs(layoutManager.location(forGlyphAt: layoutManager.glyphIndexForCharacter(at: below)).x - caretX) < 12)
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.focused?.selectedRange().location == 5)

        // From the end of the first line, where a click past it puts the caret: to the second line's end.
        view.setSelectedRange(NSRange(location: NSMaxRange(lines[0]), length: 0), affinity: .upstream, stillSelecting: false)
        editing.list.engine.caretMovedByHand()
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.focused?.selectedRange().location == NSMaxRange(lines[1]))

        // From the second line, down to the last, then to the row below; and back up.
        for _ in 2..<lines.count {
            editing.press(#selector(NSResponder.moveDown(_:)))
        }
        #expect(editing.caret.map { $0.index == 0 && NSLocationInRange($0.offset, lines[lines.count - 1]) } == true)
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret?.index == 2)
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.caret.map { $0.index == 0 && NSLocationInRange($0.offset, lines[lines.count - 1]) } == true)
    }

    /// A press lands on the line under it, at the nearest of the line's caret stops (`nearestStop(to:on:in:)`), as AppKit
    /// finds one on a line its own search gets right (the first cell's first, and the last cell's), where it's AppKit's
    /// place: and below the last cell's last line too (a wrapped cell's later lines, beside a short last cell), where that
    /// search finds the row's end (`BlockLayoutManager`), right to left and in a script drawn in several parts as well.
    /// The character an input method or Look Up finds there (`characterIndex(for:)`) is on that line too.
    @Test
    func pressesInARowLandOnTheLineUnderThem() throws {
        let filler = (0..<40).map { "word\($0)" }.joined(separator: " ")
        let hebrew = Array(repeating: "שלום עולם", count: 20).joined(separator: " ")
        let devanagari = Array(repeating: "दुकान में किताबें", count: 12).joined(separator: " ")
        let rows = [
            ("| \(filler) | ab<br>cd |\n| - | - |\n", false), ("| \(hebrew) | שלום עולם |\n| - | - |\n", false),
            ("| \(devanagari) | दुकान में |\n| - | - |\n", true)
        ]
        for (markdown, clusters) in rows {
            let editing = Editing(markdown)
            defer { editing.close() }
            editing.place(0, 0)
            let view = try #require(editing.focused)
            let layoutManager = try #require(view.layoutManager)
            let container = try #require(view.textContainer)
            let origin = view.textContainerOrigin
            let rect = { (line: NSRange) in
                layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: line.location), effectiveRange: nil)
            }
            let first = Self.lineRanges(in: view, upTo: view.cellRanges[0])
            let last = Self.lineRanges(in: view, upTo: view.cellRanges[1])
            #expect(first.count > 2)
            for (number, line) in (first + last).enumerated() {
                var underOnLine = 0
                for across in stride(from: rect(line).minX - 4, to: rect(line).maxX + 4, by: 1.5) {
                    let point = NSPoint(x: across, y: rect(line).midY)
                    let shown = view.characterIndexForInsertion(at: NSPoint(x: across + origin.x, y: point.y + origin.y))
                    // AppKit's own place on a line it gets right, where its characters are one part each: past the
                    // character's middle, after it, but never past a line's ending.
                    if !clusters, number == 0 || number >= first.count {
                        var between: CGFloat = 0
                        let character = layoutManager.characterIndex(
                            for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &between
                        )
                        let ends = [0x0A, 0x2028].contains((view.string as NSString).character(at: character))
                        #expect(shown == character + (between > 0.5 && !ends ? 1 : 0), "\(across)")
                    }
                    // At a wrapped line's end, before or after the space it wraps at, which show at the same place.
                    let stop = try #require(Self.nearestStop(to: point, on: line, in: view))
                    let wrapEnd = [NSMaxRange(line) - 1, NSMaxRange(line)]
                    let atWrap = (view.string as NSString).character(at: NSMaxRange(line) - 1) == 0x20 && Set([stop, shown]) == Set(wrapEnd)
                    #expect(stop == shown || atWrap, "\(number) \(across)")
                    // The character under the point, as an input method or Look Up asks for it, is on the line too.
                    let inView = NSPoint(x: across + origin.x, y: point.y + origin.y)
                    let screen = try #require(view.window).convertPoint(toScreen: view.convert(inView, to: nil))
                    let under = view.characterIndex(for: screen)
                    #expect(under == NSNotFound || NSLocationInRange(under, line) || under == NSMaxRange(line), "\(number) \(across)")
                    underOnLine += NSLocationInRange(under, line) ? 1 : 0
                    // Asked apart, how far through it the point is agrees.
                    var through: CGFloat = 0
                    _ = layoutManager.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: &through)
                    #expect(layoutManager.fractionOfDistanceThroughGlyph(for: point, in: container) == through, "\(number) \(across)")
                }
                #expect(underOnLine > 0, "\(number)")
            }
        }
    }

    /// ↑ and ↓ inside a cell, and with Shift, are AppKit's own, from every place (a wrap's start shown at the line's end
    /// too, and runs of two), landing on the line above or below: beside the last cell's lines, its image, or its shorter
    /// lines of another script; in the last cell; in one column; right to left too; and below the last cell's last line,
    /// where AppKit's own search finds the row's end (`BlockLayoutManager`).
    @Test
    func movesInsideACellLandOnItsLines() throws {
        let long = (0..<40).map { "word\($0)" }.joined(separator: " ")
        let lines = { (word: String) in Array(repeating: word, count: 7).joined(separator: " ") }
        let hebrew = { (count: Int) in Array(repeating: "שלום עולם", count: count).joined(separator: " ") }
        let rows: [(String, CellImage?)] = [
            ("| \(long) | b |\n| - | - |\n", nil), ("| a | \(long) |\n| - | - |\n", nil), ("| \(long) |\n| - |\n", nil),
            ("| \(hebrew(5)) | \(hebrew(28)) |\n| - | - |\n", nil), ("| \(hebrew(20)) | x |\n| - | - |\n", nil),
            ("| \(hebrew(14)) | שלום |\n| - | - |\n", nil), ("| \(long) | `x` |\n| - | - |\n", nil),
            ("| \(hebrew(14)) | <img src=\"t.png\" width=\"20\" height=\"27\"> |\n| - | - |\n", CellImage(name: "t.png", width: 20, height: 27)),
            ("| \(lines("aaaa"))<br>bb<br>\(lines("cccc"))<br>dd | ![](p.png) |\n| - | - |\n", CellImage(name: "p.png", width: 40, height: 40))
        ]
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        for (markdown, image) in rows {
            let editing = Editing(markdown)
            defer { editing.close() }
            if let image {
                _ = try Self.loadImage(in: editing, folder: folder.url, named: image.name, width: image.width, height: image.height)
            }
            editing.place(0, 0)
            let view = try #require(editing.focused)
            for column in view.cellRanges.indices {
                let cellLines = Self.lineRanges(in: view, upTo: view.cellRanges[column])
                for start in Self.caretStarts(on: cellLines, in: view) {
                    for upward in [false, true] {
                        for count in [1, 2] where cellLines.indices.contains(start.shownOn + (upward ? -count : count)) {
                            try Self.expectMovesOntoLines(start, upward: upward, count: count, lines: cellLines, in: editing)
                        }
                    }
                }
            }
        }
    }

    private struct CellImage {
        let name: String
        let width: Int
        let height: Int
    }

    /// A caret place, and the line (of a cell's) it shows on.
    private struct CaretStart {
        let location: Int
        let affinity: NSSelectionAffinity
        let shownOn: Int

        func place(in view: TextBlockView) {
            view.setSelectedRange(NSRange(location: location, length: 0), affinity: affinity, stillSelecting: false)
        }
    }

    /// Every caret place on a cell's `lines`, and a wrap's start shown upstream at the end of the line before.
    private static func caretStarts(on lines: [NSRange], in view: TextBlockView) -> [CaretStart] {
        let text = view.string as NSString
        return lines.enumerated().flatMap { index, line in
            let wraps = index > 0 && !TypedText.lineBreaks.contains(Unicode.Scalar(text.character(at: line.location - 1)) ?? " ")
            return (line.location..<NSMaxRange(line)).map { CaretStart(location: $0, affinity: .downstream, shownOn: index) }
                + (wraps ? [CaretStart(location: line.location, affinity: .upstream, shownOn: index - 1)] : [])
        }
    }

    /// `count` presses of ↑ or ↓ from `start` land on each line they go to; with Shift, selecting from `start` to there.
    private static func expectMovesOntoLines(_ start: CaretStart, upward: Bool, count: Int, lines: [NSRange], in editing: Editing) throws {
        let view = try #require(editing.focused)
        let name = "\(start.location) \(start.affinity == .upstream) \(upward) \(count)"
        for extending in [false, true] {
            start.place(in: view)
            view.selectionAnchor = start.location
            editing.list.engine.caretMovedByHand()
            let move = switch (upward, extending) {
            case (true, false): #selector(NSResponder.moveUp(_:))
            case (false, false): #selector(NSResponder.moveDown(_:))
            case (true, true): #selector(NSResponder.moveUpAndModifySelection(_:))
            case (false, true): #selector(NSResponder.moveDownAndModifySelection(_:))
            }
            for step in 1...count {
                editing.press(move)
                let selected = try #require(editing.focused?.selectedRange())
                let (focus, anchor) = upward ? (selected.location, NSMaxRange(selected)) : (NSMaxRange(selected), selected.location)
                let along = lines[start.shownOn + (upward ? -step : step)]
                #expect(caretPlaces(of: along, in: view).contains(focus), "\(name) \(extending) \(step)")
                #expect(!extending || anchor == start.location, "\(name) \(step)")
            }
        }
    }

    /// The nearest to `point` (in the text container) of `line`'s caret stops as TextKit lays them out, in display order
    /// (so right-to-left text and characters drawn in several parts take theirs), short of the line's ending: where a
    /// press there puts the caret, found without searching by a point.
    private static func nearestStop(to point: NSPoint, on line: NSRange, in view: TextBlockView) -> Int? {
        guard let layoutManager = view.layoutManager, line.length > 0 else {
            return nil
        }
        let count = layoutManager.getLineFragmentInsertionPoints(
            forCharacterAt: line.location, alternatePositions: false, inDisplayOrder: true, positions: nil, characterIndexes: nil
        )
        var positions = [CGFloat](repeating: 0, count: count)
        var characters = [Int](repeating: 0, count: count)
        _ = layoutManager.getLineFragmentInsertionPoints(
            forCharacterAt: line.location, alternatePositions: false, inDisplayOrder: true, positions: &positions, characterIndexes: &characters
        )
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: line.location), effectiveRange: nil)
        let places = caretPlaces(of: line, in: view)
        let stops = zip(positions, characters).filter { places.contains($0.1) }
        return stops.min { abs(fragment.minX + $0.0 - point.x) < abs(fragment.minX + $1.0 - point.x) }?.1
    }

    /// Where the caret can be on `line`: from its start to its end, short of the line's ending (a hard break, the cell's)
    /// where it has one, past which is the next line's or cell's start.
    private static func caretPlaces(of line: NSRange, in view: TextBlockView) -> ClosedRange<Int> {
        let text = view.string as NSString
        let last = NSMaxRange(line) - 1
        let ends = line.length > 0 && last < text.length && TypedText.lineBreaks.contains(Unicode.Scalar(text.character(at: last)) ?? " ")
        return line.location...(ends ? last : NSMaxRange(line))
    }

    /// A press on a line's top edge is that line's; on an empty line (between two hard breaks), or past the end of a
    /// cell before an empty last one, the caret stays on that line, short of its ending; ↑ and ↓ go through an empty line
    /// one press at a time.
    @Test
    func pressesOnALinesEdgesAndEmptyLinesStayOnThem() throws {
        let filler = (0..<14).map { "m\($0)" }.joined(separator: " ")
        let editing = Editing("| \(filler) \(filler)<br><br>\(filler) | x |\n| - | - |\n\n| \(filler) \(filler) |  |\n| - | - |\n")
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        let layoutManager = try #require(view.layoutManager)
        let lines = Self.lineRanges(in: view, upTo: view.cellRanges[0])
        let empty = try #require(lines.firstIndex { (view.string as NSString).substring(with: $0) == "\u{2028}" })
        let rect = { (line: NSRange) in
            layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: line.location), effectiveRange: nil)
        }
        let origin = view.textContainerOrigin
        for across in [rect(lines[empty]).minX + 2, rect(lines[empty]).maxX - 2] {
            let point = NSPoint(x: across + origin.x, y: rect(lines[empty]).midY + origin.y)
            #expect(view.characterIndexForInsertion(at: point) == lines[empty].location)
        }
        // A line's top edge, on the line below the empty one.
        let below = lines[empty + 1]
        let top = view.characterIndexForInsertion(at: NSPoint(x: rect(below).minX + 1 + origin.x, y: rect(below).minY + origin.y))
        #expect(NSLocationInRange(top, below))

        view.setSelectedRange(NSRange(location: below.location + 1, length: 0))
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.focused?.selectedRange().location == lines[empty].location)
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.focused.map { NSLocationInRange($0.selectedRange().location, lines[empty - 1]) } == true)
        editing.press(#selector(NSResponder.moveDown(_:)))
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.focused.map { NSLocationInRange($0.selectedRange().location, below) } == true)

        editing.place(2, 0)
        let second = try #require(editing.focused)
        #expect(second.string.hasSuffix("\n\n"))
        let last = try #require(Self.lineRanges(in: second, upTo: second.cellRanges[0]).last)
        let secondLayout = try #require(second.layoutManager)
        let lastRect = secondLayout.lineFragmentRect(forGlyphAt: secondLayout.glyphIndexForCharacter(at: last.location), effectiveRange: nil)
        for across in stride(from: lastRect.minX + 4, to: lastRect.maxX, by: 9) {
            let found = second.characterIndexForInsertion(at: NSPoint(x: across + origin.x, y: lastRect.midY + origin.y))
            #expect(found >= last.location && found <= second.cellRanges[0].upperBound, "\(across)")
        }
    }

    /// A press below a short cell's only line, beside a taller cell, lands on that line on the side of its character the
    /// press is nearer: AppKit takes it from the search's fraction there, measured from the character's leading edge, the
    /// right one in right-to-left text.
    @Test
    func aPressBelowAShortCellTakesTheNearerSide() throws {
        let long = (0..<40).map { "word\($0)" }.joined(separator: " ")
        for (markdown, rightToLeft) in [("| a | \(long) |\n| - | - |\n", false), ("| ש | \(long) |\n| - | - |\n", true)] {
            let editing = Editing(markdown)
            defer { editing.close() }
            editing.place(0, 0)
            let view = try #require(editing.focused)
            let layoutManager = try #require(view.layoutManager)
            let glyph = layoutManager.glyphIndexForCharacter(at: 0)
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let left = line.minX + layoutManager.location(forGlyphAt: glyph).x
            let right = layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).maxX
            #expect(view.bounds.height > line.maxY + view.textContainerOrigin.y + 20)
            for (share, after) in [(0.1, rightToLeft), (0.9, !rightToLeft)] {
                let point = NSPoint(x: left + (right - left) * share + view.textContainerOrigin.x, y: line.maxY + view.textContainerOrigin.y + 10)
                #expect(view.characterIndexForInsertion(at: point) == (after ? 1 : 0), "\(rightToLeft) \(share)")
            }
        }
    }

    /// The character ranges of `view`'s lines that `range` covers, top to bottom.
    private static func lineRanges(in view: TextBlockView, upTo range: NSRange) -> [NSRange] {
        guard let layoutManager = view.layoutManager else {
            return []
        }
        var lines: [NSRange] = []
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, lineGlyphs, _ in
            lines.append(layoutManager.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil))
        }
        return lines
    }
}
