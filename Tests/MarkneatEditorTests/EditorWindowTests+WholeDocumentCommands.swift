import AppKit
import MarkneatEditorCore
import MarkneatKit
import Testing

@_spi(Benchmarks) @testable import MarkneatEditor

/// Commands over a whole document: ⌘A then a format, and Replace All, change thousands of runs a block or two apart,
/// shown afresh together off screen and run by run on it.
extension EditorWindowTests {
    /// ⌘A then Bold styles every paragraph, between code blocks and dividers it leaves alone; every block shows its leaf,
    /// where the view is and at the far end, and undoing and redoing it do too.
    @Test
    func aFormatOverEveryBlockShowsEachAfresh() {
        let source = (0..<120).map { "Paragraph \($0) of text.\n\n```\ncode \($0)\n```\n\n---\n" }.joined(separator: "\n")
        let bolded = source.replacingOccurrences(of: #"(Paragraph \d+ of text\.)"#, with: "**$1**", options: .regularExpression)
        let editing = Editing(source)
        defer { editing.close() }
        let list = editing.list
        editing.place(0, 0)
        list.pressSelectAll()
        list.engine.formatInline(.bold)
        #expect(editing.markdown == bolded)
        // Where the view is, then at the last paragraph, the caret taken there (a block with the keyboard stays mounted).
        func expectShown() {
            Self.expectViewsMatchModel(editing)
            editing.place(editing.document.leaves.count - 3, 0)
            list.engine.tileBlocks()
            Self.expectViewsMatchModel(editing)
            Self.expectTiled(list)
            editing.place(0, 0)
            list.pressSelectAll()
        }
        expectShown()
        editing.controller.undoManager.undo()
        #expect(editing.markdown == source)
        expectShown()
        editing.controller.undoManager.redo()
        #expect(editing.markdown == bolded)
        expectShown()
    }

    /// Replace All in every paragraph, a heading apart: two matches a block, replaced in one read of it, and shown afresh
    /// where the view is and at the far end; undone as one step.
    @Test
    func replaceAllInEveryOtherBlockShowsEachAfresh() {
        let source = (0..<300).map { "Para \($0): a needle, and a needle.\n\n## Heading \($0)\n" }.joined(separator: "\n")
        let editing = Editing(source)
        defer { editing.close() }
        let list = editing.list
        let matches = list.findMatches(of: "needle")
        #expect(matches.count == 600)
        list.replaceAll(matches, with: "pin")
        #expect(editing.markdown == source.replacingOccurrences(of: "needle", with: "pin"))
        Self.expectViewsMatchModel(editing)
        list.engine.scroll(toLeaf: editing.document.leaves.count - 1)
        list.engine.tileBlocks()
        Self.expectViewsMatchModel(editing)
        Self.expectTiled(list)
        editing.controller.undoManager.undo()
        #expect(editing.markdown == source)
        Self.expectViewsMatchModel(editing)
        #expect(!editing.controller.undoManager.canUndo)
    }

    /// Replace All leaves a match across a row's cells as it is, and the caret after a match it replaced in the same row
    /// moves on past only that one's replacement.
    @Test
    func replaceAllPutsTheCaretPastOnlyWhatItReplaced() {
        let editing = Editing("| foo | x foo y |\n| --- | --- |\n\nText.\n")
        defer { editing.close() }
        // "foo\tx foo y": across the cells, then in the second, before the caret.
        let start = DocumentText(editing.document).start(ofLeaf: 0)
        let ranges = [NSRange(location: start, length: 5), Self.match("foo", inLeaf: 0, editing, occurrence: 1)]
        editing.place(0, 9)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 9))
        let client = editing.list.findClient
        #expect(client.shouldReplaceCharacters(inRanges: ranges.map { NSValue(range: $0) }, with: ranges.map { _ in "barbaz" }))
        for range in ranges.reversed() {
            client.replaceCharacters(in: range, with: "barbaz")
        }
        client.didReplaceCharacters()
        #expect(editing.markdown == "| foo | x barbaz y |\n| --- | --- |\n\nText.\n")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 12))
    }

    /// A scattered commit whose change finds it changed nothing (a format over text that has it beside text it can't go
    /// on) records no step and tells the app the file didn't change; the view goes on from the document it committed,
    /// the one a save re-based.
    @Test
    func aScatteredCommitThatChangesNothingRecordsNoStep() {
        let editing = Editing("One.\n\nTwo.\n")
        defer { editing.close() }
        var session = editing.document
        var filesChanged: [Bool] = []
        session = MarkdownSerializer.serialize(session).document
        #expect(editing.list.engine.document?.leaves.isIdentical(to: session.leaves) == false)
        editing.controller.commit = { change, changesFile in
            change(&session)
            filesChanged.append(changesFile())
            return session
        }
        var changed: [Int]?
        let committed = editing.list.engine.commitStructural(touching: 0, named: "Bold", changing: changed ?? []) { _ in
            changed = []
        }
        #expect(!committed)
        #expect(filesChanged == [false])
        #expect(!editing.controller.undoManager.canUndo)
        #expect(editing.list.engine.document?.leaves.isIdentical(to: session.leaves) == true)
        #expect(editing.markdown == "One.\n\nTwo.\n")
    }

    /// Runs at most `joinedGap` leaves apart are shown afresh as one, unless a leaf between is one `across` keeps out (a
    /// block on screen, whose measured height would go back to an estimate).
    @Test
    func runsJoinOnlyAcrossAFewLeavesNotShown() {
        #expect(BlockListEngine.joinedGap == 8)
        // Gaps of 8, 9, and 18 leaves.
        let runs = [0..<2, 10..<11, 20..<22, 40..<41]
        #expect(BlockListEngine.joined(runs, across: { _ in true }) == [0..<11, 20..<22, 40..<41])
        #expect(BlockListEngine.joined(runs, across: { !$0.contains(5) }) == runs)
    }

    /// The span a command changed, found skipping the leaves both documents share, is the one a walk over every leaf
    /// finds: after edits anywhere, of any kind, and between documents that share nothing.
    @Test
    func changedSpansMatchAWalkOverEveryLeaf() {
        let source = (0..<400).map { "Block \($0).\n\n- item \($0)\n" }.joined(separator: "\n")
        let base = MarkdownParser.parse(SourceBuffer(source))
        var random = SeededRandom(seed: 0x5BA9)
        for step in 0..<80 {
            var edited = step % 10 == 9 ? MarkdownParser.parse(SourceBuffer(source)) : base
            for _ in 0..<(step % 3 + 1) {
                let leaf = random.next(edited.leaves.count)
                switch random.next(4) {
                case 0: _ = edited.split(at: DocumentPosition(index: leaf, offset: 1))
                case 1 where leaf > 0: _ = edited.mergeWithPrevious(at: leaf)
                case 2: edited.deleteBlocks(leaf..<min(leaf + 1 + random.next(30), edited.leaves.count))
                default: edited.replaceText(in: 0..<1, ofLeaf: leaf, with: "Z")
                }
            }
            #expect(BlockListEngine.changedSpan(from: base, to: edited) == Self.walkedChangedSpan(from: base, to: edited), "step \(step)")
        }
        #expect(BlockListEngine.changedSpan(from: base, to: base) == nil)
    }

    /// `changedSpan` as it was, comparing every leaf of each document.
    private static func walkedChangedSpan(from old: MarkdownDocument, to new: MarkdownDocument) -> Range<Int>? {
        let same: (Leaf, Leaf) -> Bool = BlockListEngine.same
        var start = 0
        for (before, after) in zip(old.leaves, new.leaves) {
            guard same(before, after) else {
                break
            }
            start += 1
        }
        let delta = new.leaves.count - old.leaves.count
        guard start < max(old.leaves.count, new.leaves.count) else {
            return nil
        }
        var end = start
        var index = max(start, start - delta)
        for (before, after) in zip(old.leaves.dropFirst(index), new.leaves.dropFirst(index + delta)) {
            if !same(before, after) {
                end = index + 1
            }
            index += 1
        }
        return start..<max(end, min(start + max(-delta, 0) + (delta == 0 ? 1 : 0), old.leaves.count))
    }
}
