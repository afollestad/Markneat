import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// What idle measuring remembers it found measured (`BlockListEngine.idleMeasured`), through edits.
extension EditorWindowTests {
    /// Typing on screen keeps it, since the blocks typed in are measured again as the view tiles; an edit to a block
    /// off screen forgets it, since that block is an estimate again.
    @Test
    func idleMeasuringForgetsWhatItFoundOnlyForEditsOffScreen() throws {
        let markdown = (0..<200).map { "Paragraph \($0) with a few words in it." }.joined(separator: "\n\n") + "\n"
        let list = BlockListView(theme: EditorTheme(textSize: 14, accent: Self.accent))
        let frame = CGRect(x: -3000, y: -3000, width: 520, height: 400)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = list
        defer { window.close() }
        list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
        window.layoutIfNeeded()
        list.tile()
        let key = IdleMeasured.Key(generation: list.engine.generation, width: list.engine.index.width, count: list.engine.index.count)
        list.engine.idleMeasured = IdleMeasured(key: key, items: 0...(list.engine.index.count - 1))

        let onScreen = list.engine.index.leaf(ofItem: try #require(list.engine.mounted.keys.min()))
        _ = list.engine.commitEdit(touching: onScreen) { _ = $0.replaceText(in: 0..<0, ofLeaf: onScreen, with: "x") }
        #expect(list.engine.idleMeasured != nil)

        let offScreen = try #require(list.engine.document?.leaves.count) - 1
        #expect(list.engine.mounted.keys.allSatisfy { list.engine.index.leaf(ofItem: $0) != offScreen })
        _ = list.engine.commitEdit(touching: offScreen) { _ = $0.replaceText(in: 0..<0, ofLeaf: offScreen, with: "x") }
        #expect(list.engine.idleMeasured == nil)
    }

    /// A batch near the view that lands after the view's width changed throws its heights away, measured at the old
    /// width, though it started after the change, and the next batch starts then: none waits for the view to tile again.
    @Test(arguments: [false, true])
    func aBatchNearTheViewOutlastedByAResizeHandsOnToTheNext(startedFirst: Bool) async throws {
        // Lines that wrap more often in the narrower column.
        let words = String(repeating: "with enough words in it to wrap across the column ", count: 8)
        let markdown = (0..<400).map { "Paragraph \($0) \(words)" }.joined(separator: "\n\n") + "\n"
        let list = BlockListView(theme: EditorTheme(textSize: 14, accent: Self.accent))
        let frame = CGRect(x: -3000, y: -3000, width: 520, height: 400)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = list
        defer { window.close() }
        list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
        window.layoutIfNeeded()
        list.tile()
        // The batch near the top, from showing the document, would be the one scrolling finds under way.
        list.engine.prefetch?.cancel()
        list.engine.prefetch = nil
        list.engine.scroll(toLeaf: 200)
        let batch = try #require(list.engine.prefetch)
        #expect(!list.engine.isIdlePrefetch)
        let measuredBefore = Set((0..<list.engine.index.count).filter(list.engine.index.isMeasured))
        if startedFirst {
            // Into its measuring, off the main actor, which finishes only once this test waits.
            await Task.yield()
        }
        window.setContentSize(NSSize(width: 440, height: 400))
        window.layoutIfNeeded()
        list.tile()
        #expect(list.engine.prefetch == batch)
        await batch.value
        let next = try #require(list.engine.prefetch)
        #expect(!list.engine.isIdlePrefetch)
        await next.value
        let shown = list.engine.visibleItems(list.engine.columnGeometry())
        // Not those mounted at the old width, which keep their heights rescaled to the new one (`BlockHeightIndex`).
        let near = try Self.offScreenRows(list).filter { $0.item > shown.upperBound && !measuredBefore.contains($0.item) }.prefix(8)
        #expect(near.count == 8)
        #expect(near.allSatisfy { list.engine.index.isMeasured($0.item) && abs($0.indexed - $0.laidOut) <= 1 })
    }
}
