import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit

@testable import MarkneatMobile

/// Selecting on the canvas, within a block and across blocks.
extension SnapshotTests {
    @Test func selectingGoesOnIntoTheNextBlock() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 1))

        editor.view.canvas.perform(.extend(.line(forward: true)))
        editor.view.canvas.perform(.extend(.character(forward: true)))
        editor.view.canvas.insertText("X")

        #expect(editor.markdown == "OXo\n")
    }

    /// A key window, as in the app, gives the text interaction the input system's word of the selection, not ours.
    @Test func aShiftMoveIntoAnotherBlockShowsTheSelection() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\n\(String(repeating: "Two words ", count: 8))\n", caretAt: DocumentPosition(index: 1, offset: 50))
        editor.view.window?.makeKey()
        let canvas = editor.view.canvas
        let display = try #require(canvas.selectionDisplay)

        canvas.perform(.extend(.line(forward: false)))
        canvas.perform(.extend(.line(forward: false)))
        try #require(editor.view.engine.selection?.focus.index == 0)
        display.layoutManagedSubviews()

        // Drawn on whole pixels.
        let shown = display.highlightView.selectionRects.map(\.rect)
        let wanted = canvas.selectionRects(for: try #require(canvas.selectedTextRange)).map(\.rect)
        try #require(!wanted.isEmpty)
        #expect(shown.count == wanted.count && zip(shown, wanted).allSatisfy { abs($0.minY - $1.minY) < 1 && abs($0.minX - $1.minX) < 1 })
    }

    /// ⇧⌥↓ and ⌥↓ at a paragraph's end go on to the next one's, as on the Mac.
    @Test func paragraphMovesGoOnFromAParagraphsEnd() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("```\nalpha\nbeta\ngamma\n```\n", caretAt: DocumentPosition(index: 0, offset: 2))
        let canvas = editor.view.canvas

        canvas.perform(.extend(.paragraph(forward: true)))
        canvas.perform(.extend(.paragraph(forward: true)))
        canvas.insertText("X")
        #expect(editor.markdown == "```\nalX\ngamma\n```\n")

        canvas.perform(.moveToParagraphEnd)
        canvas.perform(.moveToParagraphEnd)
        canvas.insertText("Y")
        #expect(editor.markdown == "```\nalX\ngammaY\n```\n")

        // From a selection, as the Mac's ⌥↓, to the end of the paragraph it ends in.
        canvas.perform(.moveToParagraphStart)
        canvas.perform(.extend(.word(forward: true)))
        canvas.perform(.moveToParagraphEnd)
        canvas.insertText("Z")
        #expect(editor.markdown == "```\nalX\ngammaYZ\n```\n")

        // Backing off a step too far shrinks the selection, as on the Mac.
        canvas.perform(.extend(.paragraph(forward: false)))
        canvas.perform(.extend(.paragraph(forward: false)))
        canvas.perform(.extend(.paragraph(forward: true)))
        canvas.insertText("W")
        #expect(editor.markdown == "```\nalXW\n```\n")

        // Past the anchor, the selection grows from where its focus was.
        canvas.perform(.moveLeft)
        canvas.perform(.moveLeft)
        canvas.perform(.extend(.character(forward: true)))
        canvas.perform(.extend(.paragraph(forward: false)))
        canvas.insertText("V")
        #expect(editor.markdown == "```\nVW\n```\n")
    }

    @Test func aWordMoveBackPastTheAnchorGrowsTheSelection() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("```\nalpha bravo charlie\n```\n", caretAt: DocumentPosition(index: 0, offset: 8))
        let canvas = editor.view.canvas

        canvas.perform(.extend(.word(forward: true)))
        canvas.perform(.extend(.word(forward: false)))
        canvas.insertText("X")
        #expect(editor.markdown == "```\nalpha X charlie\n```\n")
    }

    @Test func aRangeSetAcrossBlocksBecomesTheListsSelection() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas
        let range = try #require(canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 1)), to: Place(DocumentPosition(index: 1, offset: 2))
        ))

        canvas.selectedTextRange = range

        #expect(canvas.text(in: range) == "ne\nTw")
        let rects = canvas.selectionRects(for: try #require(canvas.selectedTextRange))
        #expect(rects.first?.containsStart == true && rects.last?.containsEnd == true)
        canvas.insertText("X")
        #expect(editor.markdown == "OXo\n")
    }

    @Test func aSelectionAcrossBlocksOutlastsTheKeyboard() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One two\n\nThree\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas
        canvas.selectedTextRange = canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 1)), to: Place(DocumentPosition(index: 1, offset: 2))
        )

        _ = canvas.resignFirstResponder()
        _ = canvas.becomeFirstResponder()
        let caret = Place(DocumentPosition(index: 0, offset: 3))
        canvas.selectedTextRange = canvas.textRange(from: caret, to: caret)
        editor.view.engine.run(.toggle(.bold))

        #expect(editor.view.engine.selection == nil)
        #expect(!editor.markdown.contains("**Th"))
    }

    @Test func theListsTapTakesWhatTheTextInteractionDoesNot() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Text\n\n- [ ] Task\n\n---\n\n<div>hi</div>\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let engine = editor.view.engine
        let geometry = engine.columnGeometry()
        func middle(ofLeaf leaf: Int) -> CGPoint {
            CGPoint(x: geometry.leading + 8, y: (engine.blockTop(ofLeaf: leaf, geometry) + engine.blockBottom(ofLeaf: leaf, geometry)) / 2)
        }
        let box = try #require(editor.view.canvas.chrome.lazy.compactMap { item -> CGRect? in
            if case .checkbox(let rect, _, _, _) = item { rect } else { nil }
        }.first)

        let canvas = editor.view.canvas
        func interactionTakes(_ point: CGPoint) -> Bool { canvas.interactionShouldBegin(canvas.textInteraction, at: point) }
        #expect(interactionTakes(middle(ofLeaf: 0)))
        #expect(!interactionTakes(CGPoint(x: box.midX, y: box.midY)))
        #expect(!interactionTakes(middle(ofLeaf: 2)))
        #expect(!interactionTakes(middle(ofLeaf: 3)))
    }

    @Test func theCaretShowsForTheKeyboardTheListsTapGives() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n", caretAt: DocumentPosition(index: 0, offset: 1))

        #expect(editor.view.canvas.selectionDisplay?.isActivated == true)
        _ = editor.view.canvas.resignFirstResponder()
        #expect(editor.view.canvas.selectionDisplay?.isActivated == false)
    }

    @Test func theCaretGoesAsTheCanvasLetsGoOfTheKeyboard() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n", caretAt: DocumentPosition(index: 0, offset: 1))
        let display = try #require(editor.view.canvas.selectionDisplay)
        func caretShows() -> Bool {
            let cursor = display.cursorView
            return cursor.window != nil && !cursor.isHidden && cursor.alpha > 0
        }
        display.layoutManagedSubviews()
        try #require(caretShows())

        _ = editor.view.canvas.resignFirstResponder()

        #expect(!caretShows())
    }

    @Test func noCaretShowsWhileTheHeaderHasTheKeyboard() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nBody\n", caretAt: DocumentPosition(index: 1, offset: 0))
        editor.view.engine.editFrontMatterSource()
        editor.view.layoutIfNeeded()
        editor.view.canvas.perform(.cancel)

        #expect(editor.view.engine.keyboardAtFrontMatterHeader)
        #expect(editor.view.canvas.selectedTextRange == nil)
        #expect(editor.view.canvas.selectionDisplay?.isActivated == false)
    }

    @Test(arguments: [true, false]) func aTapPastAWrappedLinesEndShowsTheCaretOnThatLine(inTappedBlock: Bool) throws {
        let editor = try Editor()
        defer { editor.close() }
        let words = "alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar papa"
        editor.show("\(words) \(words)\n\nEnd\n", caretAt: DocumentPosition(index: inTappedBlock ? 0 : 1, offset: 0))
        let engine = editor.view.engine
        let canvas = editor.view.canvas
        let block = try #require(engine.mounted[engine.item(holding: DocumentPosition(index: 0, offset: 0))]?.view.textBlock)
        var lineOne = NSRange()
        block.layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &lineOne)
        let wrap = NSMaxRange(lineOne)
        func place(_ offset: Int) -> Place { Place(DocumentPosition(index: 0, offset: offset)) }
        let lineOneY = canvas.caretRect(for: place(0)).midY
        let lineTwoY = canvas.caretRect(for: place(wrap)).midY
        let geometry = engine.columnGeometry()
        func tap(_ point: CGPoint) throws {
            let found = try #require(canvas.closestPosition(to: point))
            canvas.selectedTextRange = canvas.textRange(from: found, to: found)
        }
        func caretY() throws -> CGFloat {
            canvas.caretRect(for: try #require(canvas.selectedTextRange).end).midY
        }

        try tap(CGPoint(x: geometry.leading + geometry.width - 2, y: lineOneY))
        #expect(Place.of(try #require(canvas.selectedTextRange).end) == DocumentPosition(index: 0, offset: wrap))
        #expect(abs(try caretY() - lineOneY) < 1)
        canvas.perform(.moveDown)
        #expect(abs(try caretY() - lineTwoY) < 1)

        try tap(CGPoint(x: geometry.leading + 1, y: lineTwoY))
        #expect(abs(try caretY() - lineTwoY) < 1)

        try tap(CGPoint(x: geometry.leading + geometry.width - 2, y: lineOneY))
        canvas.perform(.moveToLineEnd)
        #expect(abs(try caretY() - lineOneY) < 1)
        canvas.perform(.moveToLineStart)
        #expect(Place.of(try #require(canvas.selectedTextRange).end) == DocumentPosition(index: 0, offset: 0))

        try tap(CGPoint(x: geometry.leading + geometry.width - 2, y: lineOneY))
        canvas.insertText("X")
        #expect(editor.markdown.hasPrefix(String(words.prefix(wrap)) + "X"))
        canvas.deleteBackward()
        #expect(abs(try caretY() - lineTwoY) < 1)
    }

    @Test(arguments: [String(repeating: "abcdefghij", count: 40), String(repeating: "日本語の文章を書きます。", count: 20)])
    func lineEndOnALineWrappedMidWordStaysOnThatLine(text: String) throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("\(text)\n\nEnd\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let engine = editor.view.engine
        let canvas = editor.view.canvas
        let block = try #require(engine.mounted[engine.item(holding: DocumentPosition(index: 0, offset: 0))]?.view.textBlock)
        var lineOne = NSRange(), lineTwo = NSRange()
        block.layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &lineOne)
        let wrap = NSMaxRange(lineOne)
        block.layoutManager.lineFragmentRect(forGlyphAt: wrap, effectiveRange: &lineTwo)
        try #require(NSMaxRange(lineTwo) < (text as NSString).length)
        func place(_ offset: Int) -> Place { Place(DocumentPosition(index: 0, offset: offset)) }
        let lineOneY = canvas.caretRect(for: place(0)).midY
        func placeCaret(at offset: Int) {
            canvas.selectedTextRange = canvas.textRange(from: place(offset), to: place(offset))
        }
        func selected() throws -> PlaceRange {
            try #require(canvas.selectedTextRange as? PlaceRange)
        }

        placeCaret(at: wrap / 2)
        canvas.perform(.moveToLineEnd)
        #expect(try selected().upper.offset == wrap)
        #expect(abs(canvas.caretRect(for: try selected().end).midY - lineOneY) < 1)
        canvas.perform(.moveToLineEnd)
        #expect(try selected().upper.offset == wrap)
        #expect(abs(canvas.caretRect(for: try selected().end).midY - lineOneY) < 1)
        canvas.perform(.extend(.lineEdge(forward: false)))
        canvas.perform(.moveToLineEnd)
        #expect(try selected().upper.offset == wrap)
        #expect(abs(canvas.caretRect(for: try selected().end).midY - lineOneY) < 1)
        canvas.perform(.moveToLineStart)
        #expect(try selected().upper.offset == 0)

        placeCaret(at: wrap / 2)
        canvas.perform(.extend(.lineEdge(forward: true)))
        #expect(try selected().upper.offset == wrap)
        canvas.perform(.extend(.lineEdge(forward: true)))
        #expect(try selected().upper.offset == wrap)
        canvas.perform(.extend(.line(forward: true)))
        #expect(NSLocationInRange(engine.lineLocation(NSMaxRange(block.textSelection), in: block), lineTwo))

        // A backward selection's moved end lends the kept upper end no flag.
        let lineThreeY = canvas.caretRect(for: place(NSMaxRange(lineTwo))).midY
        placeCaret(at: NSMaxRange(lineTwo))
        canvas.perform(.extend(.line(forward: false)))
        canvas.perform(.extend(.line(forward: false)))
        canvas.perform(.extend(.lineEdge(forward: true)))
        #expect(try selected().lower.offset == wrap)
        canvas.perform(.moveToLineEnd)
        #expect(abs(canvas.caretRect(for: try selected().end).midY - lineThreeY) < 1)
    }

    /// Kana and kanji alike are as wide, so ⇧↑ or ⇧↓ from a line's end lands at the next one's.
    @Test func aSelectionFromAWrappedLinesEndGrowsALineAtATime() throws {
        let editor = try Editor()
        defer { editor.close() }
        let text = String(repeating: "日本語の文章を書きます", count: 20)
        editor.show("Intro\n\n\(text)\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let engine = editor.view.engine
        let canvas = editor.view.canvas
        let block = try #require(engine.mounted[engine.item(holding: DocumentPosition(index: 1, offset: 0))]?.view.textBlock)
        var lineOne = NSRange(), lineTwo = NSRange(), lineThree = NSRange()
        block.layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &lineOne)
        let wrap = NSMaxRange(lineOne)
        block.layoutManager.lineFragmentRect(forGlyphAt: wrap, effectiveRange: &lineTwo)
        block.layoutManager.lineFragmentRect(forGlyphAt: NSMaxRange(lineTwo), effectiveRange: &lineThree)
        try #require(NSMaxRange(lineThree) < (text as NSString).length)
        func selectUpFromLineTwosEnd() throws {
            let place = Place(DocumentPosition(index: 1, offset: wrap + 2))
            canvas.selectedTextRange = canvas.textRange(from: place, to: place)
            canvas.perform(.moveToLineEnd)
            canvas.perform(.extend(.line(forward: false)))
            try #require(block.textSelection == NSRange(location: wrap, length: NSMaxRange(lineTwo) - wrap))
        }
        func caret() throws -> DocumentPosition {
            let range = try #require(canvas.selectedTextRange as? PlaceRange)
            try #require(range.lower == range.upper)
            return range.lower
        }

        try selectUpFromLineTwosEnd()
        canvas.perform(.pageDown)
        canvas.perform(.pageUp)
        canvas.perform(.extend(.line(forward: false)))
        #expect(engine.selection?.focus.index == 0)
        try selectUpFromLineTwosEnd()
        canvas.perform(.extend(.lineEdge(forward: false)))
        #expect(block.textSelection.location == 0)
        try selectUpFromLineTwosEnd()
        canvas.perform(.moveUp)
        #expect(try caret() == DocumentPosition(index: 1, offset: wrap))
        try selectUpFromLineTwosEnd()
        canvas.perform(.moveToLineStart)
        #expect(try caret() == DocumentPosition(index: 1, offset: wrap))

        let lineOnesEnd = Place(DocumentPosition(index: 1, offset: wrap), upstream: true)
        canvas.selectedTextRange = canvas.textRange(from: lineOnesEnd, to: lineOnesEnd)
        canvas.perform(.extend(.line(forward: true)))
        canvas.perform(.extend(.line(forward: true)))
        #expect(block.textSelection == NSRange(location: wrap, length: NSMaxRange(lineThree) - wrap))
    }

    @Test func aSelectionBackFromTheBlockAboveGoesOnFromTheWrappedLineItLandsOn() throws {
        let editor = try Editor()
        defer { editor.close() }
        let text = String(repeating: "日本語の文章を書きます", count: 20)
        editor.show("Intro\n\n\(text)\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let engine = editor.view.engine
        let canvas = editor.view.canvas
        let block = try #require(engine.mounted[engine.item(holding: DocumentPosition(index: 1, offset: 0))]?.view.textBlock)
        var lineOne = NSRange(), lineTwo = NSRange(), lineThree = NSRange()
        block.layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: &lineOne)
        let wrap = NSMaxRange(lineOne)
        block.layoutManager.lineFragmentRect(forGlyphAt: wrap, effectiveRange: &lineTwo)
        block.layoutManager.lineFragmentRect(forGlyphAt: NSMaxRange(lineTwo), effectiveRange: &lineThree)
        try #require(NSMaxRange(lineThree) < (text as NSString).length)
        let place = Place(DocumentPosition(index: 1, offset: wrap + 2))
        canvas.selectedTextRange = canvas.textRange(from: place, to: place)
        canvas.perform(.moveToLineEnd)
        canvas.perform(.extend(.line(forward: false)))
        canvas.perform(.extend(.line(forward: false)))
        try #require(engine.selection?.focus.index == 0)

        canvas.perform(.extend(.line(forward: true)))
        try #require(engine.selection == nil && block.textSelection == NSRange(location: wrap, length: NSMaxRange(lineTwo) - wrap))
        canvas.perform(.extend(.line(forward: false)))
        #expect(engine.selection?.focus.index == 0)

        // The kept end, at line three's start, stays there: ↓ from it goes to line four.
        let lineThreesStart = Place(DocumentPosition(index: 1, offset: NSMaxRange(lineTwo)))
        canvas.selectedTextRange = canvas.textRange(from: lineThreesStart, to: lineThreesStart)
        canvas.perform(.extend(.lineEdge(forward: true)))
        for _ in 0..<3 {
            canvas.perform(.extend(.line(forward: false)))
        }
        try #require(engine.selection?.focus.index == 0)
        canvas.perform(.extend(.line(forward: true)))
        try #require(block.textSelection == NSRange(location: wrap, length: NSMaxRange(lineTwo) - wrap))
        canvas.perform(.moveDown)
        let caret = try #require(canvas.selectedTextRange as? PlaceRange)
        #expect(caret.isEmpty && caret.lower.offset > NSMaxRange(lineThree))
    }

    @Test func aTapInACellsTopPaddingIsInThatCell() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("| A | B | C |\n| --- | --- | --- |\n| foo |  | bar |\n\nEnd\n", caretAt: DocumentPosition(index: 3, offset: 0))
        let engine = editor.view.engine
        let canvas = editor.view.canvas
        let geometry = engine.columnGeometry()
        let cell = DocumentPosition(index: 2, offset: 4)

        let found = try #require(canvas.closestPosition(to: CGPoint(
            x: engine.caretLine(at: cell, isEnd: false, wholeRows: false, geometry).caretX + 4, y: engine.blockTop(ofLeaf: 2, geometry) + 2
        )))

        #expect(Place.of(found) == cell)
        #expect(!Place.isUpstream(found))
    }

    @Test func positionsStepOverTheBreakBetweenBlocks() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 3))
        let canvas = editor.view.canvas
        let end = Place(DocumentPosition(index: 0, offset: 3))

        let next = try #require(canvas.position(from: end, offset: 2))

        #expect(Place.of(next) == DocumentPosition(index: 1, offset: 1))
        #expect(canvas.offset(from: end, to: next) == 2)
    }

    @Test func aSelectionStepsForwardThroughATable() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\n| a |\n| - |\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas

        for _ in 0..<7 {
            let range = try #require(canvas.selectedTextRange)
            let end = try #require(canvas.position(from: range.end, offset: 1))
            canvas.selectedTextRange = canvas.textRange(from: range.start, to: end)
        }

        #expect(canvas.selectedTextRange.map { Place.of($0.end) } == DocumentPosition(index: 3, offset: 1))
    }

    @Test func aWordsEdgeStaysInItsBlock() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Seed packets.\n\nSketch it\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let canvas = editor.view.canvas
        let inWord = Place(DocumentPosition(index: 0, offset: 10))

        let end = canvas.tokenizer.position(from: inWord, toBoundary: .word, inDirection: .storage(.forward))
        let word = canvas.tokenizer.rangeEnclosingPosition(inWord, with: .paragraph, inDirection: .storage(.forward))

        #expect(end.map(Place.of)?.index == 0)
        #expect(word.map { Place.of($0.end) } == DocumentPosition(index: 0, offset: 13))
    }
}

/// Selecting in a block too long to show whole: within one of its segments, and across them.
extension SnapshotTests {
    @Test(arguments: [false, true])
    func aRangeSetAcrossSegmentsIsTheListsAndOneWithinASegmentIsItsViews(paragraph: Bool) throws {
        let editor = try Editor()
        defer { editor.close() }
        let source = paragraph
            ? (0..<60_000).map { "w\($0)" }.joined(separator: " ") + "\n"
            : "```\n" + (0..<2_000).map { "line \($0)" }.joined(separator: "\n") + "\n```\n"
        editor.show(source, caretAt: DocumentPosition(index: 0, offset: 0))
        let engine = editor.view.engine
        let canvas = editor.view.canvas
        let segments = try #require(engine.document.flatMap { engine.segmented[$0.leaves[0].id] })
        let text = PlainTextProjection.text(of: try #require(engine.document).content(at: 0)) as NSString
        func select(_ from: Int, _ until: Int) throws -> UITextRange {
            let range = try #require(canvas.textRange(
                from: Place(DocumentPosition(index: 0, offset: from)), to: Place(DocumentPosition(index: 0, offset: until))
            ))
            canvas.selectedTextRange = range
            return range
        }

        let within = segments.utf16Offset(ofSegment: 2)
        _ = try select(within + 2, within + 9)
        #expect(engine.selection == nil)
        let selected = try #require(canvas.selectedTextRange)
        #expect(Place.of(selected.start).offset == within + 2 && Place.of(selected.end).offset == within + 9)

        let from = segments.utf16Offset(ofSegment: 1) + 5, until = segments.utf16Offset(ofSegment: 3) + 5
        let range = try select(from, until)
        #expect(engine.selection != nil)
        #expect(canvas.text(in: range) == text.substring(with: NSRange(location: from, length: until - from)))
        #expect(!canvas.selectionRects(for: range).isEmpty)
        canvas.insertText("X")
        let expected = text.replacingCharacters(in: NSRange(location: from, length: until - from), with: "X")
        let leaf = try #require(engine.document).content(at: 0)
        #expect(PlainTextProjection.text(of: leaf) == expected)
    }
}
