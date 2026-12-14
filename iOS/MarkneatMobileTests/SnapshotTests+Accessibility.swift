import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit

@testable import MarkneatMobile

extension SnapshotTests {
    /// With a paragraph taller than the screen filling it; the front matter header stays VoiceOver's to reach.
    @Test func activatingTheNoteGivesTheCaretWhereTheScreenStarts() throws {
        let editor = try Editor()
        defer { editor.close() }
        let long = Array(repeating: "Words in one long paragraph.", count: 600).joined(separator: " ")
        editor.show("---\ntitle: Hello\n---\n\nFirst.\n\n\(long)\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let view = editor.view
        #expect(view.accessibilityElements?.first is FrontMatterHeaderUIHost)
        _ = view.canvas.resignFirstResponder()
        view.engine.scroll(toLeaf: 2, offset: 2_000)
        view.layoutIfNeeded()

        let shown = view.contentOffset

        #expect(view.canvas.accessibilityActivate())
        let block = try #require(view.canvas.editedBlock)
        #expect(view.engine.item(of: block).map(view.engine.index.leaf(ofItem:)) == 2)
        #expect(block.textSelection.location > 0)
        #expect(view.contentOffset == shown)
    }
}
