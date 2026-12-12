import AppKit
@testable import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// A large file's start shown while the rest parses (`BlockListView.setDocument(_:keepingPlace:wholeFileBytes:)`), then the
/// whole file in its place.
extension EditorWindowTests {
    private static let previewSource: SourceBuffer = {
        let sections = (0..<200).map { section in
            "## Section \(section)\n\nParagraph \(section) with **bold** and `code`, "
                + String(repeating: "words that wrap ", count: 1 + section % 7) + "\n\n- one\n- two"
        }
        return SourceBuffer(sections.joined(separator: "\n\n") + "\n")
    }()

    /// A view showing a preview, and the whole file it's the start of.
    private struct HostedPreview {
        let window: NSWindow
        let list: BlockListView
        let preview: MarkdownDocument
        let whole: MarkdownDocument
    }

    private static func hostPreview(
        of source: SourceBuffer = previewSource,
        bytes: Int = 2_048,
        maximumBytes: Int = .max
    ) throws -> HostedPreview {
        let preview = try #require(MarkdownParser.preview(of: source, thresholdBytes: 0, bytes: bytes, maximumBytes: maximumBytes))
        let whole = MarkdownParser.parse(source, continuing: preview)
        let list = BlockListView(theme: EditorTheme(textSize: 14, accent: accent))
        let window = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 520, height: 400),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = list
        list.setDocument(preview.document, wholeFileBytes: preview.fileBytes)
        window.layoutIfNeeded()
        list.tile()
        return HostedPreview(window: window, list: list, preview: preview.document, whole: whole)
    }

    /// Below the start's blocks the canvas goes on about as far as the rest will, so the scroller's knob doesn't shrink
    /// as the rest arrives; a view among the start's blocks keeps its block at the top.
    @Test
    func aPreviewStandsInForTheRestOfTheFile() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        let preview = hosted.preview
        let whole = hosted.whole
        defer { hosted.window.close() }
        #expect(!list.isComplete)
        #expect(list.engine.restHeight > 0)
        let previewHeight = list.canvas.frame.height
        let previewLeaves = preview.leaves.count
        list.engine.scroll(toLeaf: previewLeaves / 2, offset: 4)
        let place = try #require(list.engine.topPlace())
        let block = preview.leaves[place.leaf].id

        list.setDocument(whole)
        #expect(list.isComplete)
        #expect(list.engine.restHeight == 0)
        let wholeHeight = list.canvas.frame.height
        #expect(abs(wholeHeight - previewHeight) < wholeHeight * 0.5)
        let after = try #require(list.engine.topPlace())
        #expect(whole.leaves[after.leaf].id == block)
        #expect(abs(after.offset - place.offset) < 0.5)
    }

    @Test
    func aViewIntoAPreviewsCutParagraphKeepsItsPlace() throws {
        let paragraph = Array(repeating: "word", count: 300_000).joined(separator: " ")
        let hosted = try Self.hostPreview(
            of: SourceBuffer("# Title\n\n" + paragraph + "\n\nAfter.\n"),
            bytes: MarkdownParser.previewBytes,
            maximumBytes: MarkdownParser.previewMaximumBytes
        )
        let list = hosted.list
        let preview = hosted.preview
        let whole = hosted.whole
        defer { hosted.window.close() }
        #expect(list.engine.restHeight > 0)
        list.engine.scroll(toLeaf: 1, segment: 10, offset: 4)
        let place = try #require(list.engine.topPlace())
        #expect(place.leaf == 1 && place.segment == 10)

        list.setDocument(whole)
        let after = try #require(list.engine.topPlace())
        #expect(whole.leaves[after.leaf].id == preview.leaves[1].id)
        #expect(after.segment == place.segment)
        #expect(abs(after.offset - place.offset) < 0.5)
    }

    /// Scrolled past the start's blocks, into the height standing in for the rest, the view stays that far down as the
    /// rest arrives, rather than going back to the start's last block.
    @Test
    func aViewScrolledIntoTheRestStaysThatFarDown() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        let whole = hosted.whole
        defer { hosted.window.close() }
        let target = list.engine.contentBottom + list.engine.restHeight / 2
        list.contentView.scroll(to: NSPoint(x: 0, y: target))
        list.reflectScrolledClipView(list.contentView)
        // A tile there doesn't pull the view back to the start's last block.
        list.tile()
        #expect(abs(list.contentView.bounds.minY - target) < 1)

        list.setDocument(whole)
        let limits = list.engine.scrollLimits
        #expect(abs(list.contentView.bounds.minY - min(target, limits.upper)) < 1)
        Self.expectTiled(list)
    }

    /// A selection waiting for the view (a search match) waits for the whole file, since a preview's blocks stop short
    /// of it.
    @Test
    func aPendingSelectionWaitsForTheWholeFile() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        let preview = hosted.preview
        let whole = hosted.whole
        defer { hosted.window.close() }
        let controller = EditorController()
        controller.attach(list.engine)
        let leaf = preview.leaves.count + 5
        controller.select(from: DocumentPosition(index: leaf, offset: 0), to: DocumentPosition(index: leaf, offset: 3))
        #expect(list.engine.selectedRange() == nil)

        list.setDocument(whole)
        controller.attach(list.engine)
        let range = try #require(list.engine.selectedRange())
        #expect(range.start == DocumentPosition(index: leaf, offset: 0))
        #expect(range.end == DocumentPosition(index: leaf, offset: 3))
    }

    /// A match waiting for the whole file leaves the keyboard in the view's own find bar, should the person have moved
    /// there meanwhile: it's only scrolled to.
    @Test
    func aPendingSelectionLeavesTheKeyboardInTheFindBar() async throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        defer { hosted.window.close() }
        let controller = EditorController()
        controller.attach(list.engine)
        let leaf = hosted.preview.leaves.count + 5
        controller.select(from: DocumentPosition(index: leaf, offset: 0), to: DocumentPosition(index: leaf, offset: 3))
        let show = NSMenuItem()
        show.tag = NSTextFinder.Action.showFindInterface.rawValue
        list.performFindAction(show)
        let bar = try #require(list.findBarView)
        let search = try #require(Self.firstView(NSTextField.self, in: bar))
        #expect(hosted.window.makeFirstResponder(search))
        let editor = hosted.window.firstResponder

        list.isEditable = true
        list.setDocument(hosted.whole)
        controller.attach(list.engine)
        for _ in 0..<5 {
            await Task.yield()
        }
        #expect(hosted.window.firstResponder === editor)
        #expect(list.engine.selectedRange() == nil)
    }

    /// A match waiting for the view while what had the keyboard is on its way out (source mode's text view, which
    /// SwiftUI removes only after adding the rendered view) is selected once that's gone, not only scrolled to.
    @Test
    func aPendingSelectionWaitsOutTheViewLeaving() async throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        defer { hosted.window.close() }
        let controller = EditorController()
        controller.attach(list.engine)
        let leaf = hosted.preview.leaves.count + 5
        controller.select(from: DocumentPosition(index: leaf, offset: 0), to: DocumentPosition(index: leaf, offset: 3))
        let outgoing = NSTextView(frame: NSRect(x: 0, y: 0, width: 80, height: 22))
        list.superview?.addSubview(outgoing)
        #expect(hosted.window.makeFirstResponder(outgoing))

        list.isEditable = true
        list.setDocument(hosted.whole)
        controller.attach(list.engine)
        outgoing.removeFromSuperview()
        for _ in 0..<5 {
            await Task.yield()
        }
        let range = try #require(list.engine.selectedRange())
        #expect(range.start == DocumentPosition(index: leaf, offset: 0))
        #expect(range.end == DocumentPosition(index: leaf, offset: 3))
    }

    /// At the very end of what stood in for the rest (End, ⌘↓), the view goes to the whole file's end.
    @Test
    func aViewAtTheEndOfThePreviewGoesToTheWholeFilesEnd() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        defer { hosted.window.close() }
        list.contentView.scroll(to: NSPoint(x: 0, y: list.engine.scrollLimits.upper))
        list.reflectScrolledClipView(list.contentView)

        list.setDocument(hosted.whole)
        #expect(abs(list.contentView.bounds.minY - list.engine.scrollLimits.upper) < 1)
    }

    /// The keyboard and a caret asked for as the file opens (Quick Open's) wait for the whole file: a preview takes
    /// neither, and taking the keyboard without a caret would leave typing nowhere to go.
    @Test
    func focusAskedForWhileThePreviewShowsWaitsForTheWholeFile() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        defer { hosted.window.close() }
        let controller = EditorController()
        controller.attach(list.engine)
        controller.restorePlace(in: list.engine)
        controller.focus(at: DocumentPosition(index: 0, offset: 0))
        #expect(!(hosted.window.firstResponder is TextBlockView))

        list.isEditable = true
        list.setDocument(hosted.whole)
        controller.attach(list.engine)
        #expect(hosted.window.firstResponder is TextBlockView)
        #expect(list.engine.caretPosition() == DocumentPosition(index: 0, offset: 0))
    }

    /// A person who scrolls while the rest parses keeps their place once it arrives: the caret asked for goes to the
    /// first block in view, rather than taking the view back to where it was asked for.
    @Test
    func focusAskedForGoesInViewOnceThePersonHasScrolled() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        defer { hosted.window.close() }
        let controller = EditorController()
        controller.attach(list.engine)
        controller.restorePlace(in: list.engine)
        controller.focus(at: DocumentPosition(index: 0, offset: 0))
        list.engine.scroll(toLeaf: hosted.preview.leaves.count / 2, offset: 6)
        let place = try #require(list.engine.topPlace())

        list.isEditable = true
        list.setDocument(hosted.whole)
        controller.attach(list.engine)
        let after = try #require(list.engine.topPlace())
        #expect(after.leaf == place.leaf)
        #expect(abs(after.offset - place.offset) < 0.5)
        let caret = try #require(list.engine.caretPosition())
        #expect(caret.offset == 0)
        let view = try #require(hosted.window.firstResponder as? TextBlockView)
        #expect(view.frameInList.minY >= list.engine.visibleTop)
        let above = list.engine.mounted.values.filter { $0.leaf < caret.index && list.engine.holdsCaret($0.leaf) }
        #expect(above.allSatisfy { $0.view.textBlock.frameInList.minY < list.engine.visibleTop })
    }

    /// A caret asked for while the view stays where it was put (source mode's, as the rendered view comes back) goes
    /// where it was asked for, scrolling to it.
    @Test
    func focusAskedForGoesWhereAskedWhileThePersonHasntScrolled() {
        let editing = Editing((0..<60).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n")
        defer { editing.close() }
        editing.controller.restorePlace(in: editing.list.engine)
        editing.controller.focus(at: DocumentPosition(index: 40, offset: 3))
        #expect(editing.caret == DocumentPosition(index: 40, offset: 3))
    }

    /// A short file shown afresh at the place it was last shown (source mode's caret, as the rendered view comes back)
    /// takes the caret where it was asked for, though the view, put at that place before it had a size, settles at its
    /// top once sized: no scroll of the person's.
    @Test
    func focusAskedForInAShortFileGoesWhereAsked() {
        let document = MarkdownParser.parse(SourceBuffer("One.\n\nTwo.\n\nThree, and more.\n"))
        let controller = EditorController()
        controller.adopt(generation: 1)
        func window(height: CGFloat, showing list: BlockListView) -> NSWindow {
            let window = NSWindow(
                contentRect: CGRect(x: -3000, y: -3000, width: 520, height: height), styleMask: [.titled], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = list
            window.layoutIfNeeded()
            list.tile()
            return window
        }
        // Last shown in a view short enough to scroll, at the second block.
        let shown = BlockListView(theme: EditorTheme(textSize: 14, accent: Self.accent))
        shown.setDocument(document)
        let small = window(height: 40, showing: shown)
        defer { small.close() }
        controller.attach(shown.engine)
        shown.engine.scroll(toLeaf: 1)
        #expect(shown.engine.topPlace()?.leaf == 1)
        controller.detach(shown.engine)

        let list = BlockListView(theme: EditorTheme(textSize: 14, accent: Self.accent))
        list.isEditable = true
        list.setDocument(document)
        controller.attach(list.engine)
        controller.restorePlace(in: list.engine)
        let large = window(height: 400, showing: list)
        defer { large.close() }
        #expect(list.engine.topPlace()?.leaf == 0)
        controller.focus(at: DocumentPosition(index: 2, offset: 3))
        #expect(list.engine.caretPosition() == DocumentPosition(index: 2, offset: 3))
    }

    /// The first block in view that takes the caret gets it: not a divider at the top.
    @Test
    func theCaretInViewSkipsBlocksThatHoldNone() {
        let editing = Editing("---\n\nAfter.\n")
        defer { editing.close() }
        editing.list.engine.placeCaretInView()
        #expect(editing.caret == DocumentPosition(index: 1, offset: 0))
    }

    /// The height standing in for the rest follows the start's own: a narrower window wraps the start taller, and the
    /// rest with it.
    @Test
    func theRestsHeightFollowsAWidthChange() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        defer { hosted.window.close() }
        let wide = list.engine.restHeight
        hosted.window.setContentSize(NSSize(width: 360, height: 400))
        hosted.window.layoutIfNeeded()
        list.tile()
        #expect(list.engine.restHeight > wide)
    }

    /// Shown elsewhere (source mode) while scrolled into the stand-in for the rest, the file comes back as far down, in
    /// the whole file once it has arrived.
    @Test
    func aPlaceInTheRestSurvivesTheViewGoing() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        defer { hosted.window.close() }
        let controller = EditorController()
        controller.attach(list.engine)
        let target = list.engine.contentBottom + list.engine.restHeight / 2
        list.contentView.scroll(to: NSPoint(x: 0, y: target))
        list.reflectScrolledClipView(list.contentView)
        controller.detach(list.engine)

        let next = BlockListView(theme: EditorTheme(textSize: 14, accent: Self.accent))
        hosted.window.contentView = next
        next.setDocument(hosted.whole)
        hosted.window.layoutIfNeeded()
        controller.attach(next.engine)
        controller.restorePlace(in: next.engine)
        // Within a screenful: blocks measured there hold the view on them as their estimates are replaced.
        #expect(abs(next.contentView.bounds.minY - min(target, next.engine.scrollLimits.upper)) < next.contentView.bounds.height)
    }
}
