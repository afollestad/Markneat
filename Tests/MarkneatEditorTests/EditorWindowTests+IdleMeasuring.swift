import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// What idle measuring remembers it found measured (`BlockListView.idleMeasured`), through edits.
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
        let key = IdleMeasured.Key(generation: list.generation, width: list.index.width, count: list.index.count)
        list.idleMeasured = IdleMeasured(key: key, items: 0...(list.index.count - 1))

        let onScreen = list.index.leaf(ofItem: try #require(list.mounted.keys.min()))
        _ = list.commitEdit(touching: onScreen) { _ = $0.replaceText(in: 0..<0, ofLeaf: onScreen, with: "x") }
        #expect(list.idleMeasured != nil)

        let offScreen = try #require(list.document?.leaves.count) - 1
        #expect(list.mounted.keys.allSatisfy { list.index.leaf(ofItem: $0) != offScreen })
        _ = list.commitEdit(touching: offScreen) { _ = $0.replaceText(in: 0..<0, ofLeaf: offScreen, with: "x") }
        #expect(list.idleMeasured == nil)
    }
}
