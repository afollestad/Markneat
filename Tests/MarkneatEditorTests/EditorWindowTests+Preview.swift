import AppKit
@testable import MarkneatKit
import Testing

@testable import MarkneatEditor

/// A large file's start shown while the rest parses (`BlockListView.setDocument(_:keepingPlace:complete:)`), then the
/// whole file in its place.
extension EditorWindowTests {
    private static let previewSource: SourceBuffer = {
        let sections = (0..<200).map { section in
            "## Section \(section)\n\nParagraph \(section) with **bold** and `code`, "
                + String(repeating: "words that wrap ", count: 1 + section % 7) + "\n\n- one\n- two"
        }
        return SourceBuffer(sections.joined(separator: "\n\n") + "\n")
    }()

    /// A view showing the start of `previewSource`, and the whole it's the start of.
    private struct HostedPreview {
        let window: NSWindow
        let list: BlockListView
        let preview: MarkdownDocument
        let whole: MarkdownDocument
    }

    private static func hostPreview() throws -> HostedPreview {
        let preview = try #require(MarkdownParser.preview(of: previewSource, thresholdBytes: 0, bytes: 2_048))
        let whole = MarkdownParser.parse(previewSource, continuing: preview)
        let list = BlockListView(theme: EditorTheme(textSize: 14, accent: accent))
        let window = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 520, height: 400),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = list
        list.setDocument(preview.document, complete: false)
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
        #expect(list.restHeight > 0)
        let previewHeight = list.canvas.frame.height
        let previewLeaves = preview.leaves.count
        list.scroll(toLeaf: previewLeaves / 2, offset: 4)
        let place = try #require(list.topPlace())
        let block = preview.leaves[place.leaf].id

        list.setDocument(whole, complete: true)
        #expect(list.isComplete)
        #expect(list.restHeight == 0)
        let wholeHeight = list.canvas.frame.height
        #expect(abs(wholeHeight - previewHeight) < wholeHeight * 0.5)
        let after = try #require(list.topPlace())
        #expect(whole.leaves[after.leaf].id == block)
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
        let target = list.contentBottom + list.restHeight / 2
        list.contentView.scroll(to: NSPoint(x: 0, y: target))
        list.reflectScrolledClipView(list.contentView)
        // A tile there doesn't pull the view back to the start's last block.
        list.tile()
        #expect(abs(list.contentView.bounds.minY - target) < 1)

        list.setDocument(whole, complete: true)
        let limits = list.scrollLimits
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
        controller.attach(list)
        let leaf = preview.leaves.count + 5
        controller.select(from: DocumentPosition(index: leaf, offset: 0), to: DocumentPosition(index: leaf, offset: 3))
        #expect(list.selectedRange() == nil)

        list.setDocument(whole, complete: true)
        controller.attach(list)
        let range = try #require(list.selectedRange())
        #expect(range.start == DocumentPosition(index: leaf, offset: 0))
        #expect(range.end == DocumentPosition(index: leaf, offset: 3))
    }

    /// At the very end of what stood in for the rest (End, ⌘↓), the view goes to the whole file's end.
    @Test
    func aViewAtTheEndOfThePreviewGoesToTheWholeFilesEnd() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        defer { hosted.window.close() }
        list.contentView.scroll(to: NSPoint(x: 0, y: list.scrollLimits.upper))
        list.reflectScrolledClipView(list.contentView)

        list.setDocument(hosted.whole, complete: true)
        #expect(abs(list.contentView.bounds.minY - list.scrollLimits.upper) < 1)
    }

    /// The keyboard and a caret asked for as the file opens (Quick Open's) wait for the whole file: a preview takes
    /// neither, and taking the keyboard without a caret would leave typing nowhere to go.
    @Test
    func focusAskedForWhileThePreviewShowsWaitsForTheWholeFile() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        defer { hosted.window.close() }
        let controller = EditorController()
        controller.attach(list)
        controller.focus(at: DocumentPosition(index: 0, offset: 0))
        #expect(!(hosted.window.firstResponder is TextBlockView))

        list.isEditable = true
        list.setDocument(hosted.whole, complete: true)
        controller.attach(list)
        #expect(hosted.window.firstResponder is TextBlockView)
        #expect(list.caretPosition() == DocumentPosition(index: 0, offset: 0))
    }

    /// The height standing in for the rest follows the start's own: a narrower window wraps the start taller, and the
    /// rest with it.
    @Test
    func theRestsHeightFollowsAWidthChange() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        defer { hosted.window.close() }
        let wide = list.restHeight
        hosted.window.setContentSize(NSSize(width: 360, height: 400))
        hosted.window.layoutIfNeeded()
        list.tile()
        #expect(list.restHeight > wide)
    }

    /// Shown elsewhere (source mode) while scrolled into the stand-in for the rest, the file comes back as far down, in
    /// the whole file once it has arrived.
    @Test
    func aPlaceInTheRestSurvivesTheViewGoing() throws {
        let hosted = try Self.hostPreview()
        let list = hosted.list
        defer { hosted.window.close() }
        let controller = EditorController()
        controller.attach(list)
        let target = list.contentBottom + list.restHeight / 2
        list.contentView.scroll(to: NSPoint(x: 0, y: target))
        list.reflectScrolledClipView(list.contentView)
        controller.detach(list)

        let next = BlockListView(theme: EditorTheme(textSize: 14, accent: Self.accent))
        hosted.window.contentView = next
        next.setDocument(hosted.whole)
        hosted.window.layoutIfNeeded()
        controller.attach(next)
        controller.restorePlace(in: next)
        // Within a screenful: blocks measured there hold the view on them as their estimates are replaced.
        #expect(abs(next.contentView.bounds.minY - min(target, next.scrollLimits.upper)) < next.contentView.bounds.height)
    }
}
