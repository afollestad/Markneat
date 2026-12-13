import AppKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

@MainActor
struct BlockViewPoolTests {
    /// A returned view comes back for the next block, emptied of the last one's text.
    @Test
    func reusesAndClearsViews() {
        let pool = BlockViewPool<TextBlockView>()
        let view = pool.dequeue()
        let block = RenderedBlock(text: NSAttributedString(string: "Some text"), appearance: .text, topPadding: 0, bottomPadding: 0, sidePadding: 0)
        _ = view.show(block, width: 200)
        pool.enqueue(view)
        #expect(view.isHidden)
        #expect(view.string.isEmpty)
        #expect(pool.dequeue() === view)
        #expect(!view.isHidden)
    }

    /// A host a table's row hid its scroller in comes back with one for the code block it shows next.
    @Test
    func hostsComeBackWithTheirScroller() throws {
        let pool = BlockViewPool<TextBlockView>()
        let host = try #require(pool.dequeue(hosted: true).host)
        host.hasHorizontalScroller = false
        pool.enqueue(host.textView)
        #expect(pool.dequeue(hosted: true).host === host)
        #expect(host.hasHorizontalScroller)
    }

    /// Past its capacity, a pool lets views go rather than holding every one a long scroll ever made.
    @Test
    func keepsNoMoreThanItsCapacity() {
        let pool = BlockViewPool<TextBlockView>()
        let views = (0..<(BlockViewPool<TextBlockView>.capacity + 10)).map { _ in pool.dequeue() }
        views.forEach(pool.enqueue)
        #expect(pool.spareCount == BlockViewPool<TextBlockView>.capacity)
    }
}
