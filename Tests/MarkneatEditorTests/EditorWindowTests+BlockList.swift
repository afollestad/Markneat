import AppKit
@_spi(Benchmarks) import MarkneatEditorCore
import MarkneatKit
import SwiftUI
import Testing

@_spi(Benchmarks) @testable import MarkneatEditor

/// The rendered view in a window: which blocks it mounts, where it puts them, and what stays still as heights change.
extension EditorWindowTests {
    static var longDocumentForSwap: MarkdownDocument { longDocument }

    /// Every layout of a block on the main actor counts toward the scroll benchmark's layouts per frame, the block a
    /// keystroke measures where it is among them: counted only where tiling laid blocks out, typing reported almost none.
    @Test
    func aKeystrokeCountsItsBlocksLayout() {
        let editing = Editing("One paragraph.\n\nAnother.\n")
        defer { editing.close() }
        editing.place(0, 3)
        let before = editing.list.statistics.layouts
        editing.type("x")
        #expect(editing.text(0) == "Onex paragraph.")
        #expect(editing.list.statistics.layouts > before)
    }

    /// Scrolling lays out each block it mounts once: counted where it's filled, not again where it's mounted.
    @Test
    func scrollingCountsALayoutForEachMount() {
        let editing = Editing((0..<200).map { "Paragraph \($0) of a long document." }.joined(separator: "\n\n"))
        defer { editing.close() }
        let before = editing.list.statistics
        editing.list.engine.scroll(toLeaf: 150)
        let after = editing.list.statistics
        #expect(after.mounts > before.mounts)
        #expect(after.layouts - before.layouts == after.mounts - before.mounts)
    }

    /// A long document of varied blocks, whose estimates are off in both directions.
    private static let longDocument: MarkdownDocument = {
        var parts: [String] = []
        for section in 0..<60 {
            parts.append("## Section \(section)")
            let words = String(repeating: "wrapping words fill this paragraph ", count: 1 + section % 9)
            parts.append("Paragraph \(section): \(words)with **bold** and `code`.")
            parts.append("- one\n- two \(section)\n  - nested")
            parts.append("> A quote that runs\n>\n> over two paragraphs.")
            if section % 4 == 0 {
                parts.append("```\nlet value = \(section)\nprint(value)\n```")
            }
        }
        return MarkdownParser.parse(SourceBuffer(parts.joined(separator: "\n\n") + "\n"))
    }()

    private static func hostList(width: CGFloat = 520, height: CGFloat = 400) -> (NSWindow, BlockListView) {
        let list = BlockListView(theme: EditorTheme(textSize: 14, accent: accent))
        let window = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: width, height: height),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = list
        // The width the column gets mustn't hang on whether this Mac shows scroll bars always.
        list.scrollerStyle = .overlay
        list.setDocument(longDocument)
        window.layoutIfNeeded()
        list.tile()
        return (window, list)
    }

    private static func scroll(_ list: BlockListView, to position: CGFloat) {
        list.contentView.scroll(to: NSPoint(x: 0, y: position))
        list.reflectScrolledClipView(list.contentView)
    }

    /// Mounted blocks cover the visible rect, in order, without overlapping, each measured.
    static func expectTiled(_ list: BlockListView, sourceLocation: SourceLocation = #_sourceLocation) {
        let visible = list.contentView.bounds
        let blocks = list.engine.mounted.sorted { $0.key < $1.key }
        #expect(!blocks.isEmpty, sourceLocation: sourceLocation)
        for (previous, next) in zip(blocks, blocks.dropFirst()) {
            #expect(next.key == previous.key + 1, "mounted items are contiguous", sourceLocation: sourceLocation)
            #expect(
                next.value.view.textBlock.frameInList.minY >= previous.value.view.textBlock.frameInList.maxY - 0.01,
                "no overlap",
                sourceLocation: sourceLocation
            )
        }
        #expect(blocks.allSatisfy { list.engine.index.isMeasured($0.key) }, sourceLocation: sourceLocation)
        if let first = blocks.first, let last = blocks.last {
            #expect(
                first.value.view.textBlock.frameInList.minY <= max(visible.minY, list.engine.columnGeometry().top),
                sourceLocation: sourceLocation
            )
            #expect(
                last.value.view.textBlock.frameInList.maxY >= visible.maxY || last.key == list.engine.index.count - 1,
                sourceLocation: sourceLocation
            )
        }
    }

    @Test
    func blockListTilesTheVisibleRect() {
        let (window, list) = Self.hostList()
        defer { window.close() }
        Self.expectTiled(list)
        Self.scroll(list, to: list.canvas.frame.height / 2)
        Self.expectTiled(list)
        Self.scroll(list, to: list.canvas.frame.height)
        Self.expectTiled(list)
    }

    /// Scrolling end to end reuses a screenful of views rather than making one per block.
    @Test
    func blockListRecyclesItsViews() {
        let (window, list) = Self.hostList()
        defer { window.close() }
        var position: CGFloat = 0
        while position < list.canvas.frame.height {
            Self.scroll(list, to: position)
            position += 150
        }
        let views = list.canvas.subviews.count
        #expect(list.engine.index.count > 250)
        #expect(views < 80)
        #expect(list.engine.mounted.count < 40)
        Self.scroll(list, to: 0)
        #expect(list.canvas.subviews.count == views)
    }

    /// Scrolling up into blocks never measured changes their heights, but what's on screen moves only by the scroll.
    @Test
    func blockListKeepsTheVisibleBlocksStillAsHeightsChange() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        Self.scroll(list, to: list.canvas.frame.height * 0.6)
        let top = list.contentView.bounds.minY
        let item = try #require(list.engine.mounted.keys.filter { list.engine.mounted[$0]!.view.frameInList.minY >= top }.min())
        let before = try #require(list.engine.mounted[item]).view.textBlock.frameInList.minY - top
        let unmeasuredAbove = (0..<item).filter { !list.engine.index.isMeasured($0) }.count
        #expect(unmeasuredAbove > 0)

        Self.scroll(list, to: top - 300)
        let after = try #require(list.engine.mounted[item]).view.textBlock.frameInList.minY - list.contentView.bounds.minY
        #expect(abs(after - (before + 300)) < 0.5)
    }

    /// While the scroller's knob is dragged, the view stays where the knob puts it, though blocks it reaches measure
    /// other than estimated: holding what's on screen still would move the content against the pointer. It stays there
    /// as the knob is let go.
    @Test
    func draggingTheKnobScrollsWhereItPuts() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        Self.scroll(list, to: list.canvas.frame.height * 0.6)
        let target = list.contentView.bounds.minY - 300
        let reached = list.engine.index.item(at: Double(target - list.engine.columnGeometry().top))
        let estimated = list.engine.index.y(ofItem: reached)
        let during = try Self.dragKnob(of: list, in: window, to: target)
        #expect(abs(list.engine.index.y(ofItem: reached) - estimated) > 1, "the blocks above where the knob went measured other than estimated")
        #expect(abs(during - target) < 0.01)
        list.tile()
        #expect(abs(list.contentView.bounds.minY - target) < 0.01)
    }

    /// Dragged to the bottom, the view stays where the knob is as the tail measures taller than estimated, rather than
    /// following the end away from the pointer.
    @Test
    func draggingTheKnobToTheEndStaysThere() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        Self.scroll(list, to: list.canvas.frame.height * 0.6)
        let end = list.engine.scrollLimits.upper
        let during = try Self.dragKnob(of: list, in: window, to: end)
        #expect(list.engine.scrollLimits.upper > end + 1, "the tail measured taller than estimated")
        #expect(abs(during - end) < 0.01)
    }

    /// Scrolls to `position` as a drag of the scroller's knob would, through `BlockListScroller.knobTracking`, and
    /// returns where the view was before the knob was let go.
    private static func dragKnob(of list: BlockListView, in window: NSWindow, to position: CGFloat) throws -> CGFloat {
        let scroller = try #require(list.verticalScroller as? BlockListScroller)
        let press = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        var during: CGFloat?
        scroller.knobTracking = { _ in
            #expect(scroller.isTrackingKnob)
            scroll(list, to: position)
            during = list.contentView.bounds.minY
        }
        defer { scroller.knobTracking = nil }
        scroller.trackKnob(with: press)
        #expect(!scroller.isTrackingKnob)
        return try #require(during)
    }

    /// A narrower window rewraps every block, while the block at the top stays there.
    @Test
    func blockListKeepsItsPlaceThroughAResize() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        Self.scroll(list, to: list.canvas.frame.height * 0.4)
        let anchor = try #require(list.engine.captureAnchor(list.engine.columnGeometry()))

        window.setContentSize(NSSize(width: 360, height: 400))
        window.layoutIfNeeded()
        list.tile()
        let moved = try #require(list.engine.captureAnchor(list.engine.columnGeometry()))
        #expect(moved.item == anchor.item)
        #expect(abs(moved.offset - anchor.offset) < 0.5)
        #expect(list.engine.mounted.values.allSatisfy { $0.width <= list.engine.columnGeometry().width })
        Self.expectTiled(list)
    }

    /// A larger text size rescales and re-measures, with the same block at the top.
    @Test
    func blockListKeepsItsPlaceThroughATextSizeChange() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        Self.scroll(list, to: list.canvas.frame.height * 0.5)
        let anchor = try #require(list.engine.captureAnchor(list.engine.columnGeometry()))

        list.setTheme(EditorTheme(textSize: 20, accent: Self.accent))
        let moved = try #require(list.engine.captureAnchor(list.engine.columnGeometry()))
        #expect(moved.item == anchor.item)
        Self.expectTiled(list)
        let font = list.engine.mounted.values.first?.view.textBlock.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect((font?.pointSize ?? 0) >= 17)
    }

    /// A sliver of a block left at the view's top, under half a point (where anchor correction's rounding leaves it),
    /// is gone from view: through a resize that rewraps it taller, the block below stays at the top.
    @Test
    func aSliverAtTheTopDoesntHoldThePlace() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        let document = try #require(list.engine.document)
        let leaf = try #require((0..<document.leaves.count).first { leaf in
            PlainTextProjection.text(of: document.content(at: leaf)).hasPrefix("Paragraph 8:")
        })
        let item = list.engine.index.firstItem(ofLeaf: leaf)
        list.engine.scroll(toLeaf: leaf)
        let geometry = list.engine.columnGeometry()
        Self.scroll(list, to: geometry.top + CGFloat(list.engine.index.y(ofItem: item + 1)) - 0.2)
        let anchor = try #require(list.engine.captureAnchor(list.engine.columnGeometry()))
        #expect(anchor.item == item + 1)
        let height = list.engine.index.height(ofItem: item)
        window.setContentSize(NSSize(width: 360, height: 400))
        window.layoutIfNeeded()
        list.tile()
        #expect(list.engine.index.height(ofItem: item) > height)
        let shown = Double(list.engine.visibleTop - list.engine.columnGeometry().top) - list.engine.index.y(ofItem: item + 1)
        #expect(abs(shown + 0.2) < 0.5)
    }

    /// A reload keeps the same leaf at the top, though every block is new.
    @Test
    func blockListKeepsItsPlaceThroughAReload() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        Self.scroll(list, to: list.canvas.frame.height * 0.5)
        let place = try #require(list.engine.topPlace())

        list.setDocument(Self.longDocument)
        let reloaded = try #require(list.engine.topPlace())
        #expect(reloaded.leaf == place.leaf)
        Self.expectTiled(list)
    }

    /// Clicked, the rendered view takes the keyboard: Page Down and End move through it, as in source mode.
    @Test
    func blockListScrollsFromTheKeyboard() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        // Straight to the block: the test process is never the active app, so a click through the window would only
        // activate it, as a first click on any inactive window does.
        let block = try #require(list.engine.mounted[1]?.view.textBlock)
        // A click: released before any drag (a test mustn't post the release, `BlockListView.dragEvents`).
        list.dragEvents = { _ in }
        block.mouseDown(with: try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: block.convert(NSPoint(x: 4, y: 4), to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )))
        #expect(window.firstResponder === list.canvas)
        let page = list.contentView.bounds.height

        try Self.press(keyCode: 121, characters: "\u{F72D}", in: window)
        let paged = list.contentView.bounds.minY
        #expect(paged > page * 0.8 && paged < page)
        try Self.press(keyCode: 49, characters: " ", in: window)
        #expect(list.contentView.bounds.minY > paged)
        try Self.press(keyCode: 119, characters: "\u{F72B}", in: window)
        #expect(abs(list.contentView.bounds.maxY - list.canvas.frame.height) < 0.5)
        Self.expectTiled(list)
    }

    /// VoiceOver reads every block, those far off screen with no view too, in document order.
    @Test
    func blockListReadsEveryBlockInDocumentOrder() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        Self.scroll(list, to: list.canvas.frame.height / 3)
        Self.scroll(list, to: 0)
        let document = try #require(list.engine.document)
        let last = document.leaves.count - 1
        #expect(list.engine.mounted.values.allSatisfy { $0.leaf < last })
        let text = DocumentText(document)
        let lastRange = NSRange(location: text.start(ofLeaf: last), length: text.text(ofLeaf: last).utf16.count)
        #expect(list.canvas.accessibilityString(for: lastRange) == text.text(ofLeaf: last))
        #expect((list.canvas.accessibilityValue() as? String)?.hasPrefix("Section 0") == true)
    }

    /// A leaf jumped to with nothing above it on screen stays at the top through a resize, though the lookup that
    /// placed it sums heights in another order than the one that finds it again.
    @Test
    func blockListKeepsAJumpedToLeafAtTheTop() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        for leaf in stride(from: 40, to: 400, by: 37) {
            list.engine.scroll(toLeaf: leaf)
            window.setContentSize(NSSize(width: leaf.isMultiple(of: 2) ? 380 : 520, height: 400))
            window.layoutIfNeeded()
            list.tile()
            #expect(list.engine.topPlace()?.leaf == leaf)
        }
    }

    /// Another file in the same view shows that file, though its generation count matches the last one's, and each
    /// file's place stays with its own controller. A file not shown before opens at its very top, above its first
    /// block: a long one's opened with the padding there scrolled away.
    @Test
    func renderedViewShowsTheNextFileWithTheSameGeneration() throws {
        let model = SwappedFile()
        let window = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 520, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: SwappedFileView(model: model))
        func settle() {
            for _ in 0..<2 {
                window.layoutIfNeeded()
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
        }
        settle()
        let host = try #require(window.contentView)
        let list = try #require(Self.listView(in: host))
        #expect(abs(list.contentView.bounds.minY - list.engine.scrollLimits.lower) < 0.5)
        list.engine.scroll(toLeaf: 40)
        let firstPlace = try #require(list.engine.topPlace())

        model.showsSecond = true
        settle()
        let shown = list.engine.mounted.min { $0.key < $1.key }?.value.view.textBlock.string ?? ""
        #expect(shown.hasPrefix("Second file"))
        #expect(abs(list.contentView.bounds.minY - list.engine.scrollLimits.lower) < 0.5)
        model.showsSecond = false
        settle()
        #expect(list.engine.topPlace()?.leaf == firstPlace.leaf)
    }

    /// End goes all the way to the end, though the blocks there turn out much taller than estimated: the view stays at
    /// the end as they're measured, rather than holding the block at its top still.
    @Test
    func blockListEndReachesTheEndOfAnUnderestimatedTail() {
        let lines = (0..<30).map { _ in "x" }.joined(separator: "\n")
        // Code of one-character lines: estimated at 40 characters a line, it measures many times taller.
        let tail = Array(repeating: "```\n\(lines)\n```", count: 40)
        let markdown = (0..<20).map { "Paragraph \($0) of a few words." }.joined(separator: "\n\n") + "\n\n" + tail.joined(separator: "\n\n") + "\n"
        let list = BlockListView(theme: EditorTheme(textSize: 14, accent: Self.accent))
        let window = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 520, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = list
        list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
        window.layoutIfNeeded()
        list.tile()

        list.canvas.scrollToEndOfDocument(nil)
        #expect(abs(list.contentView.bounds.maxY - list.canvas.frame.height) < 0.5)
        Self.expectTiled(list)
    }

    /// A scroll up from the end, however small, stays: only growth below a view at rest keeps it at the end.
    @Test
    func blockListLetsATinyScrollUpFromTheEndStay() {
        let (window, list) = Self.hostList()
        defer { window.close() }
        list.canvas.scrollToEndOfDocument(nil)
        let end = list.contentView.bounds.minY
        for step in 1...4 {
            Self.scroll(list, to: end - CGFloat(step) * 0.25)
            #expect(abs(list.contentView.bounds.minY - (end - CGFloat(step) * 0.25)) < 0.01)
        }
    }

    /// Tab moves on from the rendered view to the next control, as from any view that doesn't take text.
    @Test
    func blockListPassesTabOn() throws {
        let list = BlockListView(theme: EditorTheme(textSize: 14, accent: Self.accent))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 400))
        list.frame = NSRect(x: 0, y: 30, width: 520, height: 370)
        container.addSubview(list)
        container.addSubview(field)
        let window = NSWindow(
            contentRect: container.frame.offsetBy(dx: -3000, dy: -3000),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = container
        list.setDocument(Self.longDocument)
        list.canvas.nextKeyView = field
        #expect(window.makeFirstResponder(list.canvas))

        try Self.press(keyCode: 48, characters: "\t", in: window)
        #expect(window.firstResponder === field.currentEditor() || window.firstResponder === field)
    }

    private static func listView(in view: NSView) -> BlockListView? {
        (view as? BlockListView) ?? view.subviews.lazy.compactMap(listView(in:)).first
    }

    private static func press(keyCode: UInt16, characters: String, in window: NSWindow) throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        ))
        window.sendEvent(event)
    }
}

/// Two files, each with its own controller, both at their first generation, as two freshly opened files are.
@MainActor
@Observable
private final class SwappedFile {
    /// Long, so the first file's place (leaf 40) is somewhere in it too, and opening at the top proves the place wasn't
    /// carried over.
    static let second = MarkdownParser.parse(SourceBuffer(
        "# Second file\n\n" + (0..<200).map { "Paragraph \($0) of the second file." }.joined(separator: "\n\n") + "\n"
    ))

    var showsSecond = false
    let firstController = EditorController()
    let secondController = EditorController()
}

private struct SwappedFileView: View {
    let model: SwappedFile

    var body: some View {
        MarkdownEditorView(RenderedEditorInputs(
            document: model.showsSecond ? SwappedFile.second : EditorWindowTests.longDocumentForSwap,
            generation: 1,
            theme: EditorTheme(textSize: 14, accent: EditorWindowTests.accent),
            controller: model.showsSecond ? model.secondController : model.firstController
        ))
    }
}
