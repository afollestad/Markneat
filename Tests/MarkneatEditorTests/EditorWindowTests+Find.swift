import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Find and Replace over the rendered text, through the find client AppKit's find bar reads.
extension EditorWindowTests {
    /// Gives the find bar the keyboard, as ⌘F does.
    static func focusFindBar(_ editing: Editing) throws {
        let show = NSMenuItem()
        show.tag = NSTextFinder.Action.showFindInterface.rawValue
        editing.list.performFindAction(show)
        let bar = try #require(editing.list.findBarView)
        let search = try #require(Self.firstView(NSTextField.self, in: bar))
        #expect(editing.window.makeFirstResponder(search))
    }

    /// Where `word` is in leaf `leaf`'s text, in find's string, the `occurrence`th time.
    static func match(_ word: String, inLeaf leaf: Int, _ editing: Editing, occurrence: Int = 0) -> NSRange {
        let text = DocumentText(editing.document)
        let own = text.text(ofLeaf: leaf) as NSString
        var found = own.range(of: word)
        for _ in 0..<occurrence {
            found = own.range(of: word, range: NSRange(location: NSMaxRange(found), length: own.length - NSMaxRange(found)))
        }
        return NSRange(location: text.start(ofLeaf: leaf) + found.location, length: found.length)
    }

    /// A search typed into the find bar goes on from the caret, or the selection, in the block that had the keyboard
    /// before ⌘F, not from the document's top.
    @Test
    func aSearchFromTheFindBarGoesOnFromTheCaret() throws {
        let editing = Editing("One two.\n\nThree four.\n")
        defer { editing.close() }
        let start = DocumentText(editing.document).start(ofLeaf: 1)
        let client = editing.list.findClient
        editing.place(1, 2)
        try Self.focusFindBar(editing)
        #expect(client.firstSelectedRange == NSRange(location: start + 2, length: 0))
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 6), focus: DocumentPosition(index: 1, offset: 1))
        try Self.focusFindBar(editing)
        #expect(client.firstSelectedRange == NSRange(location: start + 1, length: 5))
        // Blocks selected whole (Esc) are where it goes on from, not the caret before.
        editing.list.engine.selectBlocks(BlockSelection(anchor: 0, focus: 0))
        try #require(editing.list.engine.blockSelection != nil)
        try Self.focusFindBar(editing)
        #expect(client.firstSelectedRange == NSRange(location: 0, length: 8))
    }

    /// The caret in rendered HTML's source isn't where a search goes on from once the block shows rendered again (find
    /// went on to another block): its view still has a caret, at the end of the rendered text, which counts in source.
    @Test
    func aSearchDoesntGoOnFromHTMLShownRenderedAgain() throws {
        let editing = Editing("<p align=\"center\">foo bar</p>\n\nfoo after\n")
        defer { editing.close() }
        editing.list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 5))
        #expect(Self.view(editing, leaf: 0)?.string.hasPrefix("<p align") == true)
        try Self.focusFindBar(editing)
        editing.list.engine.selectFound(Self.match("foo", inLeaf: 1, editing))
        #expect(Self.view(editing, leaf: 0)?.string == "foo bar")
        // With nothing selected, as before any match is found.
        editing.list.engine.selection = nil
        #expect(editing.list.findClient.firstSelectedRange == NSRange(location: 0, length: 0))
    }

    /// A match Replace can't replace (across a row's cells) is refused before anything is committed: the file isn't
    /// marked edited, and there's no step to undo.
    @Test
    func aReplacementThatCantBeMadeCommitsNothing() {
        let editing = Editing("| a | b |\n| --- | --- |\n| c | d |\n")
        defer { editing.close() }
        var session = editing.document
        var commits = 0
        editing.controller.commit = { change, _ in
            commits += 1
            change(&session)
            return session
        }
        let across = NSRange(location: DocumentText(editing.document).start(ofLeaf: 2), length: 3)
        let client = editing.list.findClient
        #expect(!client.shouldReplaceCharacters(inRanges: [NSValue(range: across)], with: ["x"]))
        client.replaceCharacters(in: across, with: "x")
        client.didReplaceCharacters()
        #expect(commits == 0)
        #expect(!editing.controller.undoManager.canUndo)
    }

    /// Replace All replaces every match it can, as AppKit hands them over (last first), in one commit and one step to
    /// undo; matches across a row's cells, or in a block too large to show whole, are left as they are.
    @Test
    func replaceAllReplacesWhatItCanInOneCommit() throws {
        let code = (0..<2_000).map { "line \($0) foo" }.joined(separator: "\n")
        let source = "foo one\n\nfoo two foo\n\n| foo | x |\n| --- | --- |\n| a | b |\n\n```\n\(code)\n```\n\nlast foo\n"
        let editing = Editing(source)
        defer { editing.close() }
        let codeLeaf = 5
        try #require(editing.list.engine.segmented[editing.document.leaves[codeLeaf].id] != nil)
        var session = editing.document
        var commits = 0
        editing.controller.commit = { change, _ in
            commits += 1
            change(&session)
            return session
        }
        let header = DocumentText(editing.document).start(ofLeaf: 2)
        let ranges = [
            Self.match("foo", inLeaf: 0, editing),
            Self.match("foo", inLeaf: 1, editing),
            Self.match("foo", inLeaf: 1, editing, occurrence: 1),
            NSRange(location: header, length: 5),
            Self.match("foo", inLeaf: codeLeaf, editing),
            Self.match("foo", inLeaf: 6, editing)
        ]
        let client = editing.list.findClient
        #expect(client.shouldReplaceCharacters(inRanges: ranges.map { NSValue(range: $0) }, with: ranges.map { _ in "barbaz" }))
        for range in ranges.reversed() {
            client.replaceCharacters(in: range, with: "barbaz")
        }
        client.didReplaceCharacters()
        #expect(commits == 1)
        let replaced = source.replacingOccurrences(of: "foo one", with: "barbaz one")
            .replacingOccurrences(of: "foo two foo", with: "barbaz two barbaz")
            .replacingOccurrences(of: "last foo", with: "last barbaz")
        #expect(editing.markdown == replaced)
        #expect(Self.view(editing, leaf: 0)?.string == "barbaz one")
        #expect(Self.view(editing, leaf: 1)?.string == "barbaz two barbaz")
        editing.controller.undoManager.undo()
        #expect(editing.markdown == source)
        #expect(!editing.controller.undoManager.canUndo)
    }

    /// Should AppKit not say Replace All is done, its replacements are made by the end of the run loop's turn, unless
    /// another document came first (a reload), where their offsets would land elsewhere.
    @Test(arguments: [false, true])
    func replaceAllNobodyEndsIsMadeUnlessReloaded(reloaded: Bool) async {
        let editing = Editing("A cat.\n\nThe cat.\n")
        defer { editing.close() }
        let client = editing.list.findClient
        let ranges = [Self.match("cat", inLeaf: 0, editing), Self.match("cat", inLeaf: 1, editing)]
        #expect(client.shouldReplaceCharacters(inRanges: ranges.map { NSValue(range: $0) }, with: ["dog", "dog"]))
        for range in ranges.reversed() {
            client.replaceCharacters(in: range, with: "dog")
        }
        if reloaded {
            editing.list.setDocument(MarkdownParser.parse(SourceBuffer("A cat.\n\nThe cat.\n")))
        }
        await Task { @MainActor in }.value
        #expect(editing.markdown == (reloaded ? "A cat.\n\nThe cat.\n" : "A dog.\n\nThe dog.\n"))
        #expect(editing.list.pendingReplacements == nil)
    }

    /// Read past the end of what the document holds now (a search that began over a longer one, which an edit since
    /// replaced), find's string is never an empty range: AppKit's search asks again at the same index until it throws.
    @Test
    func findsStringPastTheEndIsNeverEmpty() {
        let editing = Editing("One.\n")
        defer { editing.close() }
        var range = NSRange()
        var boundary = ObjCBool(false)
        for index in [50, 1_000_000] {
            let string = editing.list.findClient.string(at: index, effectiveRange: &range, endsWithSearchBoundary: &boundary)
            #expect(range.length > 0 && NSLocationInRange(index, range))
            #expect(string.utf16.count == range.length)
            #expect(string.allSatisfy { $0 == "\n" })
            // Never before the end, and well before `index` once that's far past it: a search going back gets past it too.
            #expect(range.location >= 5 && (range.location == 5 || index - range.location > 1_000))
        }
    }

    /// In a read-only file, a match in rendered HTML shows in its source and is selected as it is, as in one that can be
    /// edited, so Find Next goes on to the block's next match; a match in another block shows it rendered again, as does
    /// a click elsewhere, where no block takes the keyboard to say so.
    @Test
    func aMatchInReadOnlyHTMLShowsInItsSource() throws {
        let editing = Editing("Before foo.\n\n<p align=\"center\">foo bar foo</p>\n\nAfter.\n")
        defer { editing.close() }
        editing.list.isEditable = false
        editing.window.makeFirstResponder(editing.list.canvas)
        let first = Self.match("foo", inLeaf: 1, editing)
        editing.list.engine.selectFound(first)
        #expect(editing.list.engine.findSelectedRange() == first)
        #expect(Self.view(editing, leaf: 1)?.string.hasPrefix("<p align") == true)
        let second = Self.match("foo", inLeaf: 1, editing, occurrence: 1)
        editing.list.engine.selectFound(second)
        #expect(editing.list.engine.findSelectedRange() == second)

        editing.list.engine.selectFound(Self.match("foo", inLeaf: 0, editing))
        #expect(Self.view(editing, leaf: 1)?.string == "foo bar foo")
        editing.list.engine.selectFound(first)
        #expect(Self.view(editing, leaf: 1)?.string.hasPrefix("<p align") == true)
        let after = try #require(Self.view(editing, leaf: 2))
        try editing.click(at: editing.list.canvas.convert(NSPoint(x: after.frameInList.midX, y: after.frameInList.midY), to: nil))
        #expect(Self.view(editing, leaf: 1)?.string == "foo bar foo")
    }

    /// In a read-only file, closing the find bar shows HTML whose source find showed rendered again, which no block takes
    /// the keyboard to do, its match selected with the block whole, as a selection takes rendered HTML.
    @Test
    func closingTheFindBarShowsReadOnlyHTMLRenderedAgain() throws {
        let editing = Editing("Before.\n\n<p align=\"center\">foo bar foo</p>\n\nAfter.\n")
        defer { editing.close() }
        editing.list.isEditable = false
        try Self.focusFindBar(editing)
        editing.list.engine.selectFound(Self.match("foo", inLeaf: 1, editing, occurrence: 1))
        #expect(Self.view(editing, leaf: 1)?.string.hasPrefix("<p align") == true)
        editing.list.isFindBarVisible = false
        #expect(Self.view(editing, leaf: 1)?.string == "foo bar foo")
        let end = DocumentPosition(index: 1, offset: editing.list.engine.length(ofLeaf: 1))
        #expect(editing.list.engine.selection == DocumentSelection(anchor: DocumentPosition(index: 1, offset: 0), focus: end))
    }

    /// Closing the find bar over a read-only match deep in a tall HTML source, the view's top inside it, keeps the block
    /// in view as it shows rendered again, shorter: the top it held is past it. Scrolled away from it, the view stays.
    @Test(arguments: [false, true])
    func closingTheFindBarKeepsReadOnlyHTMLInView(scrolledAway: Bool) throws {
        let filler = (1...30).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let link = "https://example.com/" + String(repeating: "long/path/", count: 40)
        let editing = Editing(filler + "\n\n<p align=\"center\"><a href=\"\(link)\">foo</a></p>\n\n" + filler + "\n")
        defer { editing.close() }
        let html = 30
        editing.list.isEditable = false
        try Self.focusFindBar(editing)
        editing.list.engine.selectFound(Self.match("foo", inLeaf: html, editing))
        let source = try #require(Self.view(editing, leaf: html))
        // Not scrolled away, the view's top is further into the source than the block shows rendered, below the bar.
        editing.list.engine.scroll(toTop: scrolledAway ? source.frameInList.maxY + 600 : source.frameInList.maxY - 100)
        editing.list.engine.tileBlocks()
        editing.list.isFindBarVisible = false
        let shown = Self.view(editing, leaf: html)
        #expect(shown.map { $0.string == "foo" } ?? scrolledAway)
        #expect((shown?.frameInList.intersects(editing.list.contentView.bounds) ?? false) != scrolledAway)
    }

    /// A match in rendered HTML found from the find bar in a read-only file is selected where its source shows, so once
    /// the file can be edited, a paste over it replaces the match the person sees, not source they don't.
    @Test
    func aMatchInReadOnlyHTMLIsReplacedWhereItShows() throws {
        let editing = Editing("Before.\n\n<p align=\"center\">foo bar foo</p>\n")
        defer { editing.close() }
        let board = TestPasteboard()
        board.pasteboard.setString("PASTED", forType: .string)
        editing.list.pasteboard = board.pasteboard
        editing.list.isEditable = false
        try Self.focusFindBar(editing)
        editing.list.engine.selectFound(Self.match("foo", inLeaf: 1, editing, occurrence: 1))
        editing.list.isEditable = true
        editing.window.makeFirstResponder(editing.list.canvas)
        editing.list.canvas.paste(nil)
        #expect(editing.markdown == "Before.\n\n<p align=\"center\">foo bar PASTED</p>\n")
    }

    /// Find going on from rendered HTML to a match in another block while the find bar has the keyboard shows the HTML
    /// rendered again: nothing in the document takes the keyboard to say so.
    @Test
    func findGoingOnFromHTMLShowsItRenderedAgain() throws {
        let editing = Editing("<p align=\"center\">foo bar</p>\n\n| foo | x |\n| --- | --- |\n")
        defer { editing.close() }
        try Self.focusFindBar(editing)
        editing.list.engine.selectFound(Self.match("foo", inLeaf: 0, editing))
        #expect(Self.view(editing, leaf: 0)?.string.hasPrefix("<p align") == true)
        editing.list.engine.selectFound(Self.match("foo", inLeaf: 1, editing))
        #expect(Self.view(editing, leaf: 0)?.string == "foo bar")
    }

    /// Find going on from HTML whose source it showed to a match in a block below it holds that block still as the HTML
    /// shows rendered again, shorter, rather than the top of what shows: the match stays where the person saw it.
    @Test
    func findGoingOnFromHTMLHoldsTheMatchStill() throws {
        let filler = (1...30).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let link = "https://example.com/" + String(repeating: "long/path/", count: 40)
        let editing = Editing(filler + "\n\n<p align=\"center\"><a href=\"\(link)\">foo</a></p>\n\nfoo after\n\n" + filler + "\n")
        defer { editing.close() }
        let html = 30
        try Self.focusFindBar(editing)
        editing.list.engine.selectFound(Self.match("foo", inLeaf: html, editing))
        editing.list.engine.scroll(toLeaf: html)
        editing.list.engine.tileBlocks()
        #expect(Self.view(editing, leaf: html)?.string.hasPrefix("<p align") == true)
        let below = try #require(Self.view(editing, leaf: html + 1))
        let shown = below.frameInList.minY - editing.list.engine.visibleTop
        editing.list.engine.selectFound(Self.match("foo", inLeaf: html + 1, editing))
        #expect(Self.view(editing, leaf: html)?.string == "foo")
        #expect(abs(below.frameInList.minY - editing.list.engine.visibleTop - shown) < 0.5)
    }

    /// Replace All that empties the paragraph between two numbered lists joins them (`settleLists`): the later list's
    /// items show the numbers they're saved with, though no match was in them, and again once it's undone.
    @Test
    func replaceAllJoiningListsShowsTheirNumbers() throws {
        let source = "1. a\n\nfoo\n\n1. c\n2. d\n\nzz foo\n"
        let editing = Editing(source)
        defer { editing.close() }
        let ranges = [Self.match("foo", inLeaf: 1, editing), Self.match("foo", inLeaf: 4, editing)]
        let client = editing.list.findClient
        #expect(client.shouldReplaceCharacters(inRanges: ranges.map { NSValue(range: $0) }, with: ["", ""]))
        for range in ranges.reversed() {
            client.replaceCharacters(in: range, with: "")
        }
        client.didReplaceCharacters()
        #expect(editing.markdown == "1. a\n\n\n\n2. c\n3. d\n\nzz\n")
        Self.expectViewsMatchModel(editing)
        func number(_ leaf: Int) -> Int? {
            guard case .listItem(let item) = editing.document.leaves[leaf].containers.frames.first else {
                return nil
            }
            return editing.list.engine.displayNumber(of: item, atDepth: 0, leaf: leaf)
        }
        #expect(number(2) == 2 && number(3) == 3)
        editing.controller.undoManager.undo()
        #expect(editing.markdown == source)
        Self.expectViewsMatchModel(editing)
        #expect(number(2) == 1 && number(3) == 2)
    }

    /// In a read-only file, a click below rendered HTML find showed the source of shows it rendered again with the
    /// clicked block held still under the pointer, so the click selects nothing across blocks; a Shift-click extends from
    /// the source, which stays showing.
    @Test(arguments: [false, true])
    func aReadOnlyClickBelowRevealedHTMLHoldsTheClickedBlock(extending: Bool) throws {
        let filler = (1...30).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let link = "https://example.com/" + String(repeating: "long/path/", count: 40)
        let after = (1...10).map { "After \($0)." }.joined(separator: "\n\n")
        let editing = Editing(filler + "\n\n<p align=\"center\"><a href=\"\(link)\">foo</a></p>\n\n" + after + "\n")
        defer { editing.close() }
        let html = 30
        editing.list.engine.scroll(toLeaf: html - 2)
        editing.list.engine.tileBlocks()
        editing.list.isEditable = false
        editing.window.makeFirstResponder(editing.list.canvas)
        editing.list.engine.selectFound(Self.match("foo", inLeaf: html, editing))
        #expect(Self.view(editing, leaf: html)?.string.hasPrefix("<p align") == true)
        let clicked = try #require(Self.view(editing, leaf: html + 2))
        let shown = clicked.frameInList.minY - editing.list.engine.visibleTop
        let point = editing.list.canvas.convert(NSPoint(x: clicked.frameInList.minX + 4, y: clicked.frameInList.midY), to: nil)
        if extending {
            let down = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: .shift, timestamp: 0,
                windowNumber: editing.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            editing.list.dragEvents = { _ in }
            defer { editing.list.dragEvents = nil }
            editing.list.canvas.mouseDown(with: down)
            #expect(Self.view(editing, leaf: html)?.string.hasPrefix("<p align") == true)
            return
        }
        try editing.click(at: point)
        #expect(Self.view(editing, leaf: html)?.string.hasPrefix("<p align") == false)
        #expect(abs(clicked.frameInList.minY - editing.list.engine.visibleTop - shown) < 0.5)
        #expect(editing.list.engine.selection.map { $0.anchor.index == $0.focus.index } ?? true)
    }

    /// In a read-only file, a click on a divider below rendered HTML find showed the source of selects the divider: the
    /// press is measured where the divider is once the HTML shows rendered again, not taken for the gap below it.
    @Test
    func aReadOnlyClickOnADividerBelowRevealedHTMLSelectsIt() throws {
        let filler = (1...30).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n")
        let link = "https://example.com/" + String(repeating: "long/path/", count: 40)
        let editing = Editing(filler + "\n\n<p align=\"center\"><a href=\"\(link)\">foo</a></p>\n\n---\n\nAfter.\n")
        defer { editing.close() }
        let html = 30
        editing.list.engine.scroll(toLeaf: html - 2)
        editing.list.engine.tileBlocks()
        editing.list.isEditable = false
        editing.window.makeFirstResponder(editing.list.canvas)
        editing.list.engine.selectFound(Self.match("foo", inLeaf: html, editing))
        #expect(Self.view(editing, leaf: html)?.string.hasPrefix("<p align") == true)
        // The source at the top, where the click's conceal holds the divider still by scrolling.
        editing.list.engine.scroll(toLeaf: html)
        editing.list.engine.tileBlocks()
        let divider = try #require(Self.view(editing, leaf: html + 1))
        try editing.click(at: editing.list.canvas.convert(NSPoint(x: divider.frameInList.midX, y: divider.frameInList.midY), to: nil))
        #expect(editing.list.engine.blockSelection == BlockSelection(anchor: html + 1, focus: html + 1))
    }

    /// A scattered in-place commit (`commitStructural(changing:)`, as formatting across blocks makes) whose run above the
    /// top changes its item count, a paragraph too large to show whole made whole, holds the top of what shows still,
    /// and so does undoing it: the anchor shifts past each run as the runs are shown, before the one tile.
    @Test
    func aScatteredEditChangingARunsItemsAboveTheTopHoldsIt() throws {
        let words = (0..<60_000).map { "w\($0)" }.joined(separator: " ")
        let code = (0..<300).map { "code line \($0)" }.joined(separator: "\n")
        let filler = (0..<30).map { "Filler \($0)." }.joined(separator: "\n\n")
        let editing = Editing("Intro.\n\n" + words + "\n\n```\n" + code + "\n```\n\nAfter para.\n\n" + filler + "\n")
        defer { editing.close() }
        let list = editing.list
        let huge = editing.document.leaves[1].id
        #expect(try #require(list.engine.segmented[huge]).segmentCount > 2)
        list.engine.scroll(toLeaf: 2, offset: 60)
        list.engine.tileBlocks()
        editing.place(2, 300)
        list.engine.tileBlocks()
        func top() -> (leaf: Int, offset: Double) {
            let shown = Double(list.contentView.bounds.minY + list.contentView.contentInsets.top - list.engine.columnGeometry().top)
            let item = list.engine.index.item(at: shown)
            return (list.engine.index.leaf(ofItem: item), shown - list.engine.index.y(ofItem: item))
        }
        let before = top()
        #expect(before.leaf == 2)
        let committed = list.engine.commitStructural(touching: 1, named: "Edit", changing: [1, 3]) { document in
            document.replaceText(in: 0..<2, ofLeaf: 3, with: "AF")
            document.replaceText(in: 0..<2, ofLeaf: 1, with: "WW")
        }
        #expect(committed && list.engine.segmented[huge] == nil)
        let committedTop = top()
        #expect(committedTop.leaf == before.leaf && abs(committedTop.offset - before.offset) < 0.5)
        Self.expectTiled(list)
        editing.controller.undoManager.undo()
        #expect(list.engine.segmented[huge] != nil)
        let undoneTop = top()
        #expect(undoneTop.leaf == before.leaf && abs(undoneTop.offset - committedTop.offset) < 0.5)
        Self.expectTiled(list)
    }

    @Test(arguments: zip(
        ["```\n" + (0..<2_000).map { "line \($0)" }.joined(separator: "\n") + "\n```", (0..<60_000).map { "w\($0)" }.joined(separator: " ")],
        ["line 1990", "w59900"]
    ))
    func aMatchPastALongBlocksFirstSegmentShowsWhereItIs(block: String, word: String) throws {
        let editing = Editing("Intro.\n\n" + block + "\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        let segments = try #require(list.engine.segmented[editing.document.leaves[1].id])
        let range = Self.match(word, inLeaf: 1, editing)
        list.findClient.selectedRanges = [NSValue(range: range)]
        list.findClient.scrollRangeToVisible(range)
        list.engine.tileBlocks()
        let local = range.location - DocumentText(editing.document).start(ofLeaf: 1)
        let segment = (0..<segments.segmentCount).last { segments.utf16Offset(ofSegment: $0) <= local } ?? 0
        #expect(segment > 0)
        let item = list.engine.index.firstItem(ofLeaf: 1) + segment
        let view = try #require(list.engine.mounted[item]?.view.textBlock)
        let start = local - segments.utf16Offset(ofSegment: segment)
        #expect((view.string as NSString).substring(with: NSRange(location: start, length: range.length)) == word)
        let window = try #require(view.window)
        let onScreen = view.firstRect(forCharacterRange: NSRange(location: start, length: range.length), actualRange: nil)
        let rect = list.contentView.convert(window.convertFromScreen(onScreen), from: nil)
        let shown = list.contentView.bounds
        // Scrolling snaps to whole points, which can leave the match a fraction past the edge it was scrolled to.
        #expect(rect.minY >= shown.minY + list.contentView.contentInsets.top - 1 && rect.maxY <= shown.maxY + 1)
    }

    @Test(arguments: [2_000, 300])
    func findingAMatchInSightInATallBlockDoesntScroll(lines: Int) throws {
        let code = (0..<lines).map { "line \($0)" }.joined(separator: "\n")
        let editing = Editing("Intro.\n\n```\n" + code + "\n```\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        #expect((list.engine.segmented[editing.document.leaves[1].id] != nil) == (lines > 400))
        func find(_ word: String) {
            let range = Self.match(word, inLeaf: 1, editing)
            list.findClient.selectedRanges = [NSValue(range: range)]
            list.findClient.scrollRangeToVisible(range)
            list.engine.tileBlocks()
        }
        find("line \(lines - 10)")
        let shown = list.contentView.bounds.minY
        find("line \(lines - 15)")
        #expect(abs(list.contentView.bounds.minY - shown) < 0.5)
    }

    /// As the find bar opens and closes, changing the clip view's top inset, the text at the top of what shows stays at
    /// the top of what shows.
    @Test
    func theFindBarKeepsTheTopOfWhatShows() throws {
        let editing = Editing((1...200).map { "Paragraph \($0) of filler text." }.joined(separator: "\n\n") + "\n")
        defer { editing.close() }
        let list = editing.list
        list.engine.scroll(toLeaf: 100, offset: 4)
        list.engine.tileBlocks()
        func top() -> (leaf: Int, offset: Double) {
            let geometry = list.engine.columnGeometry()
            let shown = Double(list.contentView.bounds.minY + list.contentView.contentInsets.top - geometry.top)
            let item = list.engine.index.item(at: shown)
            return (list.engine.index.leaf(ofItem: item), shown - list.engine.index.y(ofItem: item))
        }
        let before = top()
        try Self.focusFindBar(editing)
        list.tile()
        #expect(list.contentView.contentInsets.top > 0)
        let opened = top()
        #expect(opened.leaf == before.leaf && abs(opened.offset - before.offset) < 0.5)
        list.isFindBarVisible = false
        list.tile()
        let closed = top()
        #expect(closed.leaf == before.leaf && abs(closed.offset - before.offset) < 0.5)
    }
}
