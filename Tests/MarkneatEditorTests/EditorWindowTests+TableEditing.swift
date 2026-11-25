import AppKit
import MarkneatKit
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import MarkneatEditor

/// Editing in a table's cells as in a paragraph's text: links (⌘K, a click's card, an address pasted over text), typed
/// Markdown, the slash menu, and images; and the keys that keep to a cell (⌥⌫ and ⌥⌦ at its edges, ↑ and ↓ through its
/// lines, a line break inside raw HTML).
extension EditorWindowTests {
    private static func typeEach(_ text: String, in editing: Editing) {
        for character in text {
            editing.type(String(character))
        }
    }

    /// ⌘K links the text selected in a cell and edits the link at a caret in one, a click on it shows its card, an
    /// address pasted over a cell's text links it, and Markdown typed in a cell takes its style; across cells, there's no
    /// link to make.
    @Test
    func linksAndTypedMarkdownWorkInACell() throws {
        let editing = Editing("| Name | Site |\n| - | - |\n| apples | shop |\n")
        defer { editing.close() }
        editing.list.select(anchor: DocumentPosition(index: 2, offset: 7), focus: DocumentPosition(index: 2, offset: 11))
        editing.list.editLink()
        let host = try #require(editing.list.linkCard?.host as? NSHostingView<LinkCard>)
        host.rootView.onApply("shop", "https://shop.example")
        #expect(editing.markdown == "| Name | Site |\n| - | - |\n| apples | [shop](https://shop.example) |\n")

        editing.place(2, 9)
        editing.list.editLink()
        #expect(editing.list.linkCard?.existing?.destination == "https://shop.example")
        let edit = try #require(editing.list.linkCard?.host as? NSHostingView<LinkCard>)
        edit.rootView.onApply("store", "https://shop.example")
        #expect(editing.markdown == "| Name | Site |\n| - | - |\n| apples | [store](https://shop.example) |\n")
        try editing.clickText(2, 9)
        #expect(editing.list.isLinkCardPassive)
        editing.list.closeLinkCard()

        editing.list.select(anchor: DocumentPosition(index: 2, offset: 3), focus: DocumentPosition(index: 2, offset: 9))
        #expect(editing.list.linkableLeaf() == nil)

        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setString("https://apples.example", forType: .string)
        editing.list.select(anchor: DocumentPosition(index: 2, offset: 0), focus: DocumentPosition(index: 2, offset: 6))
        editing.list.paste(asPlainText: false)
        #expect(editing.markdown == "| Name | Site |\n| - | - |\n| [apples](https://apples.example) | [store](https://shop.example) |\n")

        editing.place(0, 4)
        Self.typeEach(" **all**", in: editing)
        #expect(editing.text(0) == "Name all\tSite")
        #expect(editing.markdown.hasPrefix("| Name **all** | Site |\n"))
    }

    /// `/` as an empty cell's text offers what a cell takes, a link, whose card opens once the `/` goes; the menu goes
    /// once the caret leaves the cell.
    @Test
    func theSlashMenuInACellOffersALink() throws {
        let editing = Editing("| a | b |\n| - | - |\n| c |  |\n")
        defer { editing.close() }
        editing.place(2, 2)
        editing.type("/")
        let menu = try #require(editing.list.slashMenu)
        #expect(menu.column == 1)
        #expect(menu.model.rows.map(\.title) == ["Link"])
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.list.slashMenu == nil)
        let host = try #require(editing.list.linkCard?.host as? NSHostingView<LinkCard>)
        host.rootView.onApply("site", "https://site.example")
        #expect(editing.markdown == "| a | b |\n| - | - |\n| c | [site](https://site.example) |\n")

        editing.place(0, 4)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.type("/")
        #expect(editing.list.slashMenu?.column == 1)
        // An input method's clause selected in the cell keeps it; the caret leaving the cell closes it.
        let view = try #require(editing.focused)
        let none = NSRange(location: NSNotFound, length: 0)
        view.setMarkedText("りんく", selectedRange: NSRange(location: 0, length: 3), replacementRange: none)
        #expect(editing.list.slashMenu != nil)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: none)
        view.unmarkText()
        #expect(editing.list.slashMenu != nil)
        editing.focused?.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(editing.list.slashMenu == nil)
        #expect(editing.markdown.hasPrefix("| a | / |\n"))
    }

    /// Images pasted, or chosen in Insert ▸ Image, at a cell's caret go in that cell, as they go in a paragraph: several
    /// chosen together go on lines of the cell, the first joining the text at the caret.
    @Test
    func imagesGoInACell() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let shot = folder.url.appendingPathComponent("shot.png")
        let png = try Self.png(width: 4, height: 4)
        try png.write(to: shot)
        let editing = Editing("| Name | Photo |\n| - | - |\n| apples |  |\n")
        defer { editing.close() }
        editing.list.setImageSource(directory: folder.url, allowsRemote: false)
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        board.pasteboard.clearContents()
        board.pasteboard.setData(png, forType: .png)
        editing.place(2, 7)
        #expect(editing.list.takesImages)
        editing.list.paste(asPlainText: false)
        let wentIn = await editing.list.imageImport?.value
        #expect(wentIn == true)
        #expect(editing.markdown == "| Name | Photo |\n| - | - |\n| apples | ![](assets/image.png) |\n")
        editing.list.insertImages([shot, shot])
        let bothWentIn = await editing.list.imageImport?.value
        #expect(bothWentIn == true)
        #expect(editing.markdown == "| Name | Photo |\n| - | - |\n| apples | ![](assets/image.png)![shot](shot.png)<br>![shot](shot.png) |\n")
        #expect(editing.document.leaves.count == 3)
    }

    /// ⌥⌫ and ⌥⌦ that AppKit would take on over a cell's edge, into the cell before or after, take what they reach of the
    /// caret's cell (its opening punctuation, its closing one), and nothing at the edge itself.
    @Test
    func wordDeletionsKeepToTheCaretsCell() throws {
        let editing = Editing("| abc. | ($5 |\n| - | - |\n")
        defer { editing.close() }
        editing.place(0, 3)
        editing.press(#selector(NSResponder.deleteWordForward(_:)))
        #expect(editing.text(0) == "abc\t($5")
        editing.place(0, 5)
        editing.press(#selector(NSResponder.deleteWordBackward(_:)))
        #expect(editing.text(0) == "abc\t$5")
        editing.place(0, 4)
        editing.press(#selector(NSResponder.deleteWordBackward(_:)))
        editing.place(0, 3)
        editing.press(#selector(NSResponder.deleteWordForward(_:)))
        #expect(editing.markdown == "| abc | $5 |\n| - | - |\n")
        editing.controller.undoManager.undo()
        #expect(editing.markdown == "| abc. | ($5 |\n| - | - |\n")
    }

    /// A line break typed in a cell's raw HTML, which its line can't hold, is refused; outside it, it's a break.
    @Test
    func aLineBreakInACellsRawHTMLIsRefused() throws {
        let markdown = "| a<span title=\"t\">b</span> | c |\n| - | - |\n"
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 7)
        editing.press(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        editing.sendReturn(.shift)
        #expect(editing.markdown == markdown)
        #expect(editing.focused?.string == "a<span title=\"t\">b</span>\nc\n")
        editing.place(0, 1)
        editing.press(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)))
        #expect(editing.markdown == "| a<br><span title=\"t\">b</span> | c |\n| - | - |\n")
    }

    /// Format ▸ Table's alignment acts on the column the caret shows in, though a save left the cell before it shorter in
    /// the model (a space at its end, which Markdown can't hold).
    @Test
    func aligningFollowsTheColumnTheCaretShowsIn() throws {
        let editing = Editing("| a | b |\n| - | :-: |\n| x | y |\n")
        defer { editing.close() }
        editing.place(2, 1)
        editing.type(" ")
        Self.readBackAsSaved(editing, leaf: 2)
        let view = try #require(editing.focused)
        view.setSelectedRange(NSRange(location: 2, length: 0))
        #expect(editing.list.canApplyTableCommand(.alignCenter))
        editing.list.applyTableCommand(.alignCenter)
        // The space the row showed goes with it, as with any command on the row.
        #expect(editing.markdown == "| a | b |\n| :-: | :-: |\n| x  | y |\n")
        #expect(!editing.list.canApplyTableCommand(.alignCenter))
    }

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
        #expect(editing.list.linkCard?.existing?.destination == "https://a.example")
        editing.list.closeLinkCard()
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
        editing.list.caretMovedByHand()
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

    /// Below a row's last line (a wrapped cell's later lines, beside a short last cell), where AppKit's own search lands
    /// at the row's end, a press is found on the line under it, as AppKit finds one on a line it gets right (past a hard
    /// break's line, at its end). Where AppKit's answer is on the line, it stands: in right-to-left text, the character a
    /// ⌘-click is on is AppKit's.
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
            // Lines AppKit gets right: the first cell's first, and the last cell's.
            let right = Self.lineRanges(in: view, upTo: view.cellRanges[0]).prefix(1) + Self.lineRanges(in: view, upTo: view.cellRanges[1])
            for line in right {
                for across in stride(from: rect(line).minX - 4, to: rect(line).maxX + 4, by: 1.5) {
                    let point = NSPoint(x: across, y: rect(line).midY)
                    var fraction: CGFloat = 0
                    let glyph = layoutManager.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: &fraction)
                    #expect(view.glyphIndex(at: point) == glyph)
                    let shown = view.characterIndexForInsertion(at: NSPoint(x: across + origin.x, y: point.y + origin.y))
                    // AppKit's own place there, where its characters are one part each: past the character's middle,
                    // after it, but never past a line's ending.
                    if !clusters {
                        var between: CGFloat = 0
                        let character = layoutManager.characterIndex(
                            for: point, in: container, fractionOfDistanceBetweenInsertionPoints: &between
                        )
                        let ends = [0x0A, 0x2028].contains((view.string as NSString).character(at: character))
                        #expect(shown == character + (between > 0.5 && !ends ? 1 : 0), "\(across)")
                    }
                    // Found on the line as off it, as AppKit finds it; at a wrapped line's end, before or after the space
                    // it wraps at, which show at the same place.
                    let pressed = try #require(view.cellLine(at: point))
                    let found = try #require(view.cellInsertionIndex(at: point, on: pressed))
                    let wrapEnd = [NSMaxRange(line) - 1, NSMaxRange(line)]
                    let atWrap = (view.string as NSString).character(at: NSMaxRange(line) - 1) == 0x20 && Set([found, shown]) == Set(wrapEnd)
                    #expect(found == shown || atWrap, "\(across)")
                }
            }
            for line in Self.lineRanges(in: view, upTo: view.cellRanges[0]).dropFirst() {
                for across in stride(from: rect(line).minX, to: rect(line).maxX, by: 7) {
                    let found = view.characterIndexForInsertion(at: NSPoint(x: across + origin.x, y: rect(line).midY + origin.y))
                    #expect(found >= line.location && found <= NSMaxRange(line), "\(across)")
                }
            }
        }
    }

    /// ↑ and ↓ inside a cell are AppKit's own, from every place (a wrap's start shown at the line's end too, and runs of
    /// two), wherever AppKit's move lands on the line above or below: beside the last cell's lines, its image, or its
    /// shorter lines of another script; in the last cell; in one column; right to left too. Below the last cell's last
    /// line, where AppKit's goes to the row's end, they land on the line.
    @Test
    func movesInsideACellAreAppKitsWhereItFindsTheLine() throws {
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
                            try Self.expectMovesAsAppKit(start, upward: upward, count: count, lines: cellLines, in: editing)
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
            let wraps = index > 0 && !TextBlockView.lineBreaks.contains(Unicode.Scalar(text.character(at: line.location - 1)) ?? " ")
            return (line.location..<NSMaxRange(line)).map { CaretStart(location: $0, affinity: .downstream, shownOn: index) }
                + (wraps ? [CaretStart(location: line.location, affinity: .upstream, shownOn: index - 1)] : [])
        }
    }

    /// `count` presses of ↑ or ↓ from `start` land where AppKit's own moves do when each of those lands on its line, and
    /// on the line they go to otherwise.
    private static func expectMovesAsAppKit(_ start: CaretStart, upward: Bool, count: Int, lines: [NSRange], in editing: Editing) throws {
        let view = try #require(editing.focused)
        start.place(in: view)
        var landedOnEach = true
        for step in 1...count {
            if upward {
                view.moveUp(nil)
            } else {
                view.moveDown(nil)
            }
            let along = lines[start.shownOn + (upward ? -step : step)]
            landedOnEach = landedOnEach && view.caretPlaces(of: along).contains(view.selectedRange().location)
        }
        let appKit = view.selectedRange().location
        start.place(in: view)
        editing.list.caretMovedByHand()
        for _ in 1...count {
            editing.press(upward ? #selector(NSResponder.moveUp(_:)) : #selector(NSResponder.moveDown(_:)))
        }
        let moved = try #require(editing.focused?.selectedRange().location)
        let name = "\(start.location) \(start.affinity == .upstream) \(upward) \(count)"
        if landedOnEach {
            #expect(moved == appKit, "\(name)")
        } else {
            #expect(view.caretPlaces(of: lines[start.shownOn + (upward ? -count : count)]).contains(moved), "\(name)")
        }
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

    /// A link chosen in a cell's slash menu goes in that cell though a save since the `/` trimmed a space the cell before
    /// still shows; the commit takes that space back (`takeModelText(into:)`), written as the cell's padding, which reads
    /// back as the same cell.
    @Test
    func theSlashMenusLinkGoesInItsCellAfterASave() throws {
        let editing = Editing("| a | b | c |\n| - | - | - |\n| x |  | z |\n")
        defer { editing.close() }
        var session = editing.document
        editing.controller.commit = { change, _ in
            change(&session)
            return session
        }
        editing.place(2, 1)
        editing.type(" ")
        editing.press(#selector(NSResponder.insertTab(_:)))
        editing.type("/")
        #expect(editing.list.slashMenu?.column == 1)
        session = MarkdownSerializer.serialize(session).document
        editing.press(#selector(NSResponder.insertNewline(_:)))
        let host = try #require(editing.list.linkCard?.host as? NSHostingView<LinkCard>)
        host.rootView.onApply("L", "https://l.example")
        #expect(String(utf8: MarkdownSerializer.serialize(session).bytes) == "| a | b | c |\n| - | - | - |\n| x  | [L](https://l.example) | z |\n")
    }

    /// Tab after a lone `/` in a cell is the table's: the menu goes, the `/` stays, and the next cell is selected.
    @Test
    func tabAfterASlashInACellGoesOn() throws {
        let editing = Editing("| a | b |\n| - | - |\n|  | c |\n")
        defer { editing.close() }
        editing.place(2, 0)
        editing.type("/")
        #expect(editing.list.slashMenu != nil)
        editing.press(#selector(NSResponder.insertTab(_:)))
        #expect(editing.list.slashMenu == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 2, length: 1))
        #expect(editing.markdown == "| a | b |\n| - | - |\n| / | c |\n")
    }

    /// Cut alone, a cell's line break pastes back.
    @Test
    func aCellsLoneBreakPastesBack() throws {
        let editing = Editing("| c<br>e | d |\n| - | - |\n")
        defer { editing.close() }
        let board = TestPasteboard()
        editing.list.pasteboard = board.pasteboard
        editing.place(0, 0)
        editing.focused?.setSelectedRange(NSRange(location: 1, length: 1))
        editing.list.cutSelection()
        #expect(editing.markdown == "| ce | d |\n| - | - |\n")
        editing.list.paste(asPlainText: false)
        #expect(editing.markdown == "| c<br>e | d |\n| - | - |\n")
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
