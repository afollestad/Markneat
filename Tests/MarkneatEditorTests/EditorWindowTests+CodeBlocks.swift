import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Code blocks, dividers, HTML blocks, and blocks too large to show whole: Return after a fence or a rule, leaving code,
/// code's sideways scrolling, rendered HTML showing its source to edit, and segments.
extension EditorWindowTests {
    @Test
    func returnAfterAFenceMakesACodeBlock() throws {
        let editing = Editing("Intro.\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("```swift")
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves[1].kind == .code(.fenced(character: UInt8(ascii: "`"), length: 3, info: "swift")))
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        #expect(editing.focused?.host != nil)
        editing.type("let x = 1")
        // Return in code is a line of its own.
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("x")
        #expect(editing.markdown == "Intro.\n\n```swift\nlet x = 1\nx\n```\n")
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.document.leaves[1].kind == .paragraph)
        #expect(editing.text(1) == "```swift")
    }

    /// Code's colors are the text's own, so UIKit draws them too: set as it renders, and again as it's typed in.
    @Test
    func codeIsColoredAsItsTyped() throws {
        let editing = Editing("```swift\nlet a = 1\n```\n")
        defer { editing.close() }
        func color(at index: Int) -> NSColor? {
            Self.view(editing, leaf: 0)?.textStorage?.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
        }
        #expect(color(at: 0) == CodeColors.color(for: .keyword))
        #expect(color(at: 4) == CodeColors.base(panel: true))
        editing.place(0, 0)
        editing.type("// ")
        #expect(color(at: 3) == CodeColors.color(for: .comment))
        #expect(color(at: 10) == CodeColors.color(for: .comment))
    }

    @Test
    func returnAfterARuleMakesADivider() {
        let editing = Editing("Intro.\n")
        defer { editing.close() }
        editing.place(0, Int.max)
        editing.press(#selector(NSResponder.insertNewline(_:)))
        editing.type("---")
        editing.press(#selector(NSResponder.insertNewline(_:)))
        #expect(editing.document.leaves.map(\.kind) == [.paragraph, .thematicBreak, .paragraph])
        #expect(editing.caret == DocumentPosition(index: 2, offset: 0))
        editing.type("After.")
        #expect(editing.markdown == "Intro.\n\n---\n\nAfter.\n")
    }

    /// ⌘Return (Format ▸ Exit Code Block) and ↓ on the last line of trailing code go on to a paragraph after it.
    @Test
    func theCaretLeavesCodeForAParagraphAfterIt() {
        let editing = Editing("```\na\nb\n```\n")
        defer { editing.close() }
        editing.place(0, 1)
        editing.focused?.exitCodeBlock(nil)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
        editing.type("after")
        #expect(editing.markdown == "```\na\nb\n```\n\nafter\n")
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.document.leaves.count == 1)
        editing.place(0, 3)
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.document.leaves.count == 2)
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    /// Code's lines don't wrap: the block scrolls sideways, a mostly vertical scroll over it goes on to the list, and it
    /// keeps its place as it's shown again.
    @Test
    func codeScrollsSidewaysAndPassesVerticalScrollingOn() throws {
        let long = String(repeating: "word ", count: 60)
        let editing = Editing("```\n\(long)\nshort\n```\n\nShort code:\n\n```\nx\n```\n")
        defer { editing.close() }
        let view = try #require(editing.list.engine.mounted[0]?.view.textBlock)
        let host = try #require(view.host)
        #expect(view.frame.width > host.frame.width)
        #expect(host.frame.height < 80)
        #expect(host.scrollsSideways(try Self.scrollEvent(deltaX: -40, deltaY: 0)))
        #expect(!host.scrollsSideways(try Self.scrollEvent(deltaX: -10, deltaY: -40)))
        // Code that fits has nowhere to go.
        let short = try #require(editing.list.engine.mounted[2]?.view.textBlock.host)
        #expect(!short.scrollsSideways(try Self.scrollEvent(deltaX: -40, deltaY: 0)))
        host.scroll(toX: 60)
        #expect(editing.list.engine.codeScrollOffsets[editing.document.leaves[0].id] == 60)
        editing.list.setDocument(editing.document)
        #expect(editing.list.engine.mounted[0]?.view.textBlock.host?.contentView.bounds.minX == 60)
    }

    /// A tile landing while code bounces past either edge (idle measuring, an image loading) leaves it to spring back,
    /// rather than cutting the bounce short.
    @Test
    func aTileLeavesASidewaysBounceToSpringBack() throws {
        let editing = Editing("```\n\(String(repeating: "word ", count: 60))\n```\n\nAfter.\n")
        defer { editing.close() }
        let host = try #require(editing.list.engine.mounted[0]?.view.textBlock.host)
        let clip = ElasticClipView()
        clip.drawsBackground = false
        host.contentView = clip
        host.documentView = host.textView
        editing.list.engine.tileBlocks()
        let limit = host.textView.frame.width - clip.bounds.width
        #expect(limit > 20)
        for overshoot in [-20, limit + 20] {
            clip.scroll(to: NSPoint(x: overshoot, y: 0))
            host.reflectScrolledClipView(clip)
            editing.list.engine.tileBlocks()
            #expect(clip.bounds.minX == overshoot)
        }
    }

    /// Code is estimated as tall as its lines, which don't wrap however long (a minified line), and a long block's last
    /// segment as the lines it holds: each about what it measures, so the view doesn't jump as they're shown.
    @Test
    func codeIsEstimatedAsTallAsItsLines() throws {
        let minified = (0..<3).map { _ in String(repeating: "a=1;", count: 150) }.joined(separator: "\n")
        let long = (0..<(BlockRenderer.segmentLines * 2 + 10)).map { "let line\($0) = compute(\($0)) // a comment" }.joined(separator: "\n")
        let editing = Editing("```\n\(minified)\n```\n\n```\n\(long)\n```\n")
        defer { editing.close() }
        let list = editing.list
        #expect(list.engine.segmented[editing.document.leaves[1].id]?.segmentCount == 3)
        let estimates = BlockEstimator.build(editing.document, pointsPerEm: list.theme.pointsPerEm, width: list.engine.columnGeometry().width).index
        let last = list.engine.index.count - 1
        list.engine.scroll(toTop: .greatestFiniteMagnitude)
        list.engine.tileBlocks()
        for item in [0, last] {
            #expect(list.engine.index.isMeasured(item))
            let (estimated, measured) = (estimates.height(ofItem: item), list.engine.index.height(ofItem: item))
            #expect(estimated / measured > 0.8 && estimated / measured < 1.25, "item \(item): \(estimated) estimated, \(measured) measured")
        }
    }

    /// A place past a long block's first segment comes back to that segment through a reload, however tall the ones
    /// before it are estimated, and a sliver of the segment above, under half a point, comes back as it was.
    @Test(arguments: [100.0, -0.2])
    func aPlaceInALongBlocksSegmentComesBack(offset: Double) throws {
        let lines = (0..<(BlockRenderer.segmentLines * 3)).map { "let line\($0) = compute(\($0)) // a comment" }
        let editing = Editing("Intro.\n\n```\n\(lines.joined(separator: "\n"))\n```\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        #expect(list.engine.segmented[editing.document.leaves[1].id]?.segmentCount == 3)
        list.engine.scroll(toLeaf: 1, segment: 1, offset: offset)
        let place = try #require(list.engine.topPlace())
        #expect(place.leaf == 1 && place.segment == 1 && abs(place.offset - offset) < 0.5)
        list.setDocument(editing.document)
        let item = list.engine.index.firstItem(ofLeaf: 1) + 1
        let shown = Double(list.engine.visibleTop - list.engine.columnGeometry().top) - list.engine.index.y(ofItem: item)
        #expect(abs(shown - offset) < 0.5)
    }

    /// A block an edit grew past a segment's worth shows whole until it's shown afresh, split: a place far into it comes
    /// back to about the same line, not clamped to the first segment, hundreds of lines higher.
    @Test(arguments: [0.3, 0.62, 0.8, 0.95])
    func aPlaceInABlockAnEditGrewComesBackToItsLine(fraction: Double) throws {
        let lines = (700..<1_000).map { "line \($0) = \($0)" }
        let editing = Editing("Intro.\n\n```\n\(lines.joined(separator: "\n"))\n```\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        editing.place(1, 0)
        editing.type((0..<700).map { "line \($0) = compute(\($0)) // more" }.joined(separator: "\n") + "\n")
        list.tile()
        #expect(list.engine.segmented[editing.document.leaves[1].id] == nil)
        let item = list.engine.index.firstItem(ofLeaf: 1)
        list.engine.scroll(toLeaf: 1, offset: list.engine.index.height(ofItem: item) * fraction)
        let before = try #require(Self.lineAtTop(of: list))
        let saved = MarkdownParser.parse(SourceBuffer(editing.markdown))
        list.setDocument(saved)
        #expect(list.engine.segmented[saved.leaves[1].id]?.segmentCount == 3)
        let after = try #require(Self.lineAtTop(of: list))
        #expect(abs(after - before) <= 2, "line \(before) at the top before, \(after) after")
    }

    /// So too in a block whose lines wrap, brought back in a view not yet given its width (⌘/ back from source mode),
    /// whose segments stand taller until it has one, with source mode's caret in the block.
    @Test(arguments: [0.3, 0.62, 0.8, 0.95])
    func aPlaceInAGrownBlockComesBackToItsLineInAViewSizedAfter(fraction: Double) throws {
        let words = "words enough to wrap in a narrow column"
        let lines = (800..<1_000).map { "line \($0) \(words)" }
        let editing = Editing("---\n\(lines.joined(separator: "\n"))\n---\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        // After the opening fence, which front matter shows as text.
        editing.place(0, 4)
        editing.type((0..<800).map { "line \($0) \(words)" }.joined(separator: "\n") + "\n")
        list.tile()
        #expect(list.engine.segmented[editing.document.leaves[0].id] == nil)
        list.engine.scroll(toLeaf: 0, offset: list.engine.index.height(ofItem: 0) * fraction)
        let before = try #require(Self.lineAtTop(of: list))
        // As `MarkdownEditorView` shows source mode's caret back in a new view: the caret in the block, which takes none
        // once split, leaves the view where it was put back.
        editing.controller.detach(list.engine)
        editing.controller.focus(at: DocumentPosition(index: 0, offset: 10))
        let saved = MarkdownParser.parse(SourceBuffer(editing.markdown))
        let shown = BlockListView(theme: list.theme)
        shown.isEditable = true
        shown.setDocument(saved)
        editing.controller.attach(shown.engine)
        editing.controller.restorePlace(in: shown.engine)
        #expect(shown.engine.segmented[saved.leaves[0].id]?.segmentCount == 3)
        editing.window.makeFirstResponder(nil)
        editing.window.contentView = shown
        editing.window.layoutIfNeeded()
        shown.tile()
        let after = try #require(Self.lineAtTop(of: shown))
        #expect(abs(after - before) <= 2, "line \(before) at the top before, \(after) after")
        // The segments it measured on the way stand as tall as they lay out at the view's width.
        let measured = try Self.offScreenRows(shown).filter { shown.engine.index.isMeasured($0.item) }
        #expect(measured.allSatisfy { abs($0.indexed - $0.laidOut) <= 1 })
    }

    /// A block already in segments that comes back in more (a reload adding lines at its end) comes back by segment, at
    /// the same line, without measuring the segments above on the way: it was never laid out whole.
    @Test
    func aPlaceInASplitBlockComesBackBySegmentThroughAReloadSplittingItMore() throws {
        let lines = (0..<(BlockRenderer.segmentLines * 3)).map { "line \($0) = compute(\($0))" }
        let editing = Editing("Intro.\n\n```\n\(lines.joined(separator: "\n"))\n```\n\nAfter.\n")
        defer { editing.close() }
        let list = editing.list
        list.engine.scroll(toLeaf: 1, segment: 2, offset: 100)
        let before = try #require(Self.lineAtTop(of: list))
        let more = lines + (lines.count..<(lines.count + BlockRenderer.segmentLines * 2)).map { "line \($0) = compute(\($0))" }
        list.setDocument(MarkdownParser.parse(SourceBuffer("Intro.\n\n```\n\(more.joined(separator: "\n"))\n```\n\nAfter.\n")))
        #expect(list.engine.segmented[try #require(list.engine.document).leaves[1].id]?.segmentCount == 5)
        #expect(Self.lineAtTop(of: list) == before)
        let first = list.engine.index.firstItem(ofLeaf: 1)
        #expect(!list.engine.index.isMeasured(first))
    }

    /// The number of the `line N` at the top of the view.
    private static func lineAtTop(of list: BlockListView) -> Int? {
        let top = list.engine.visibleTop + 1
        let views = list.engine.mounted.values.map(\.view.textBlock)
        guard let view = views.first(where: { $0.frameInList.minY <= top && $0.frameInList.maxY > top }) else {
            return nil
        }
        let text = view.string as NSString
        let index = min(view.characterIndexForInsertion(at: NSPoint(x: 20, y: top - view.frameInList.minY)), text.length - 1)
        let line = text.substring(with: text.lineRange(for: NSRange(location: index, length: 0)))
        return line.split(separator: " ").dropFirst().first.flatMap { Int($0) }
    }

    /// An HTML block shows what it renders to until the caret goes into it (by arrow or click), when it shows its source
    /// to edit, and shows rendered again once the caret's gone.
    @Test
    func htmlShowsItsSourceWhileTheCaretIsIn() throws {
        let editing = Editing("Intro.\n\n<p align=\"center\"><b>Hi</b> there</p>\n\nAfter.\n")
        defer { editing.close() }
        func shown() throws -> TextBlockView {
            try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock)
        }
        #expect(try shown().string == "Hi there")
        #expect(try !shown().isEditable)
        #expect(!editing.list.engine.holdsCaret(1))
        let style = try shown().textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect(style?.alignment == .center)
        editing.place(2, 0)
        editing.press(#selector(NSResponder.moveUp(_:)))
        #expect(editing.caret?.index == 1)
        #expect(try shown().string.hasPrefix("<p align"))
        editing.press(#selector(NSResponder.moveDown(_:)))
        #expect(editing.caret?.index == 2)
        #expect(try shown().string == "Hi there")
        let frame = try shown().frame
        try editing.click(at: editing.list.canvas.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil))
        #expect(editing.caret?.index == 1)
        #expect(try shown().isEditable)
        // Inside the paragraph, after `<p align="center">`.
        editing.place(1, 18)
        editing.type("<i>Oh</i> ")
        editing.place(0, 0)
        #expect(try shown().string == "Oh Hi there")
        #expect(editing.markdown.contains("<p align=\"center\"><i>Oh</i> <b>Hi</b>"))
    }

    /// Return at the very start of an HTML or raw block pushes it down, the caret staying on it, where a blank line in
    /// it would read as the gap before it; at front matter's start, which nothing can go before, it does nothing.
    @Test
    func returnAtTheStartOfHTMLPushesItDown() {
        let html = Editing("Intro.\n\n<div>\nhi\n</div>\n")
        defer { html.close() }
        html.place(1, 0)
        html.press(#selector(NSResponder.insertNewline(_:)))
        #expect(html.caret == DocumentPosition(index: 2, offset: 0))
        html.place(1, 0)
        html.type("x")
        #expect(html.markdown == "Intro.\n\nx\n\n<div>\nhi\n</div>\n")
        // Elsewhere in it, Return is a line of its own.
        html.place(2, 5)
        html.press(#selector(NSResponder.insertNewline(_:)))
        #expect(html.text(2) == "<div>\n\nhi\n</div>")

        let matter = Editing("---\ntitle: x\n---\n\nAfter.\n")
        defer { matter.close() }
        matter.place(0, 0)
        matter.press(#selector(NSResponder.insertNewline(_:)))
        #expect(matter.markdown == "---\ntitle: x\n---\n\nAfter.\n")
        #expect(matter.caret == DocumentPosition(index: 0, offset: 0))
    }

    /// A selection takes rendered HTML whole or not at all, however it got an end inside the source (as from a
    /// Shift-click after editing it): Delete takes what's highlighted, never part of the source.
    @Test
    func aSelectionTakesRenderedHTMLWhole() {
        let editing = Editing("Intro.\n\n<p align=\"center\">Hi</p>\n\nAfter text.\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 5), focus: DocumentPosition(index: 2, offset: 6))
        #expect(editing.list.engine.selection?.anchor == DocumentPosition(index: 1, offset: editing.list.engine.length(ofLeaf: 1)))
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == "Intro.\n\n<p align=\"center\">Hi</p>\n\ntext.\n")
    }

    /// Rendered HTML joins nothing, as a divider doesn't: a selection ending at its top or starting at its bottom leaves
    /// it as it is, one covering it takes it whole, and the block at the other end keeps what wasn't selected, so neither
    /// the HTML's source becomes another block's text nor another block's text its source.
    @Test(arguments: [
        ("Intro text.\n\n\(renderedHTML)\n\nAfter **bold** text.\n", (0, 5), (1, 0), "Intro\n\n\(renderedHTML)\n\nAfter **bold** text.\n"),
        ("Intro text.\n\n\(renderedHTML)\n\nAfter **bold** text.\n", (1, -1), (2, 6), "Intro text.\n\n\(renderedHTML)\n\n**bold** text.\n"),
        ("Intro text.\n\n\(renderedHTML)\n\nAfter **bold** text.\n", (1, 0), (2, 6), "Intro text.\n\n**bold** text.\n"),
        ("Intro text.\n\n\(renderedHTML)\n\nAfter **bold** text.\n", (1, -1), (2, 0), "Intro text.\n\n\(renderedHTML)\n\nAfter **bold** text.\n"),
        // Taken whole with nothing left either side, it leaves an empty paragraph, as a block whose text all goes does.
        ("Intro text.\n\n\(renderedHTML)\n\nAfter.\n", (1, 0), (1, -1), "Intro text.\n\n\n\nAfter.\n"),
        ("```\ncode\n```\n\n\(renderedHTML)\n", (0, 2), (1, 0), "```\nco\n```\n\n\(renderedHTML)\n"),
        ("\(renderedHTML)\n\n```\ncode\n```\n", (0, -1), (1, 2), "\(renderedHTML)\n\n```\nde\n```\n")
    ])
    func deletingAtRenderedHTMLJoinsNothing(source: String, anchor: (Int, Int), focus: (Int, Int), expected: String) {
        let editing = Editing(source)
        defer { editing.close() }
        // -1: the block's end.
        func position(_ end: (Int, Int)) -> DocumentPosition {
            DocumentPosition(index: end.0, offset: end.1 < 0 ? editing.list.engine.length(ofLeaf: end.0) : end.1)
        }
        editing.list.engine.select(anchor: position(anchor), focus: position(focus), natively: false)
        editing.list.engine.deleteSelected()
        #expect(editing.markdown == expected)
        #expect(!MarkdownSerializer.serialize(editing.document).isReparsed)
        // Only the space between blocks selected: no step to undo.
        #expect(editing.controller.undoManager.canUndo == (expected != source))
    }

    /// Typing over a selection that takes rendered HTML whole, with nothing left of either end, puts the text in its
    /// place, never into the block after or before it.
    @Test(arguments: [
        ("Intro.\n\n\(renderedHTML)\n\nAfter.\n", 1, 1, "Intro.\n\nx\n\nAfter.\n"),
        ("Intro.\n\n\(renderedHTML)\n", 1, 1, "Intro.\n\nx\n"),
        ("Intro.\n\n\(renderedHTML)\n\n\(renderedHTML)\n\nAfter.\n", 1, 2, "Intro.\n\nx\n\nAfter.\n")
    ])
    func typingOverRenderedHTMLTakesItsPlace(source: String, first: Int, last: Int, expected: String) {
        let editing = Editing(source)
        defer { editing.close() }
        editing.list.engine.select(
            anchor: DocumentPosition(index: first, offset: 0),
            focus: DocumentPosition(index: last, offset: editing.list.engine.length(ofLeaf: last)),
            natively: false
        )
        editing.list.typeOverSelection("x", event: nil)
        #expect(editing.markdown == expected)
    }

    /// Backspace at the start of code after rendered HTML, or Delete at its end before it, joins neither: the caret goes
    /// into the HTML's source, or stays.
    @Test
    func codeNextToRenderedHTMLJoinsNothing() {
        let after = Editing("\(renderedHTML)\n\n```\ncode\n```\n")
        defer { after.close() }
        after.place(1, 0)
        after.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(after.markdown == "\(renderedHTML)\n\n```\ncode\n```\n")
        #expect(after.caret == DocumentPosition(index: 0, offset: after.list.engine.length(ofLeaf: 0)))
        let before = Editing("```\ncode\n```\n\n\(renderedHTML)\n")
        defer { before.close() }
        before.place(0, 4)
        before.press(#selector(NSResponder.deleteForward(_:)))
        #expect(before.markdown == "```\ncode\n```\n\n\(renderedHTML)\n")
    }

    /// A selection from a code block into a paragraph deletes leaving the two apart, each showing what's left of it, so
    /// typing on and undoing take up the text the view shows.
    @Test
    func deletingFromCodeIntoAParagraphShowsWhatsLeftOfEach() throws {
        let source = "```\ncode\n```\n\nMiddle.\n\nSee [docs](https://x.dev) now.\n"
        let editing = Editing(source)
        defer { editing.close() }
        func shown(_ leaf: Int) throws -> String {
            try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: leaf)]?.view.textBlock).string
        }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 2, offset: 4), natively: false)
        editing.list.engine.deleteSelected()
        #expect(editing.markdown == "```\nco\n```\n\n[docs](https://x.dev) now.\n")
        #expect(try shown(0) == "co")
        #expect(try shown(1) == "docs now.")
        editing.place(1, 9)
        editing.type("!")
        #expect(editing.markdown == "```\nco\n```\n\n[docs](https://x.dev) now.!\n")
        editing.controller.undoManager.undo()
        editing.controller.undoManager.undo()
        #expect(editing.markdown == source)
        #expect(try shown(2) == "See docs now.")
    }

    /// Typing over a selection from a code block's start into a paragraph with a link, which stay apart, goes into what's
    /// left of the paragraph, never into a block beyond it.
    @Test
    func typingOverCodeAndALinkedParagraphGoesIntoWhatsLeft() {
        let editing = Editing("Intro\n\n```\ncode\n```\n\nSee [docs](https://x.dev).\n\nOutro\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 0), focus: DocumentPosition(index: 2, offset: 4), natively: false)
        editing.list.typeOverSelection("X", event: nil)
        #expect(editing.markdown == "Intro\n\nX[docs](https://x.dev).\n\nOutro\n")
    }

    /// Find selects each match exactly, even in a block that holds no caret (a table row), so Find Next steps on from it;
    /// a match in rendered HTML shows in its source.
    @Test
    func findSelectsMatchesExactly() throws {
        let editing = Editing("| foo x | foo y |\n| --- | --- |\n\n<p align=\"center\">foo</p>\n")
        defer { editing.close() }
        let row = DocumentText(editing.document).start(ofLeaf: 0)
        editing.list.engine.selectFound(NSRange(location: row + 6, length: 3))
        #expect(editing.list.engine.findSelectedRange() == NSRange(location: row + 6, length: 3))
        // Closing the find bar keeps the match selected.
        editing.list.isFindBarVisible = true
        editing.list.isFindBarVisible = false
        #expect(editing.list.engine.findSelectedRange() == NSRange(location: row + 6, length: 3))
        let html = DocumentText(editing.document).start(ofLeaf: 2)
        editing.list.engine.selectFound(NSRange(location: html + 18, length: 3))
        #expect(editing.list.engine.findSelectedRange() == NSRange(location: html + 18, length: 3))
        let view = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 2)]?.view.textBlock)
        #expect(view.string.hasPrefix("<p align"))
    }

    /// A line starting in a right-to-left script stays at the code's leading edge, in reach.
    @Test
    func rightToLeftCodeStaysInReach() throws {
        let editing = Editing("```\nשלום עולם\nabc\n```\n")
        defer { editing.close() }
        let view = try #require(editing.list.engine.mounted[0]?.view.textBlock)
        let host = try #require(view.host)
        #expect(view.contentWidth < host.frame.width)
    }

    @Test
    func clickingADividerSelectsIt() throws {
        let editing = Editing("A\n\n---\n\nB\n")
        defer { editing.close() }
        let frame = try #require(editing.list.engine.mounted[1]?.view.textBlock.frame)
        try editing.click(at: editing.list.canvas.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil))
        #expect(editing.list.engine.blockSelection == BlockSelection(anchor: 1, focus: 1))
        editing.list.canvas.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == "A\n\nB\n")
    }

    /// A paragraph too large to lay out whole shows as plain text in segments, which take no caret.
    @Test
    func aHugeParagraphShowsInSegments() throws {
        let words = String(repeating: "lantern harbor maple ", count: 14_000)
        let editing = Editing("Intro.\n\n\(words)\n")
        defer { editing.close() }
        let segments = try #require(editing.list.engine.segmented[editing.document.leaves[1].id])
        #expect(segments.segmentCount > 4)
        #expect(!editing.list.engine.holdsCaret(1))
        // Segments end after a space: no word is cut in two.
        #expect(segments.segment(0).hasSuffix(" "))
        #expect((0..<segments.segmentCount).map(segments.segment).joined() == words.trimmingCharacters(in: .whitespaces))
    }

    private static func scrollEvent(deltaX: Int32, deltaY: Int32) throws -> NSEvent {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: deltaY, wheel2: deltaX, wheel3: 0)
        return try #require(event.flatMap(NSEvent.init(cgEvent:)))
    }
}

/// A centered HTML paragraph, which shows rendered until the caret goes in.
nonisolated private let renderedHTML = "<p align=\"center\"><b>Hi</b> there</p>"

/// A clip view that goes past its document's edges, as AppKit's does while a scroll view bounces.
private final class ElasticClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        proposedBounds
    }
}
