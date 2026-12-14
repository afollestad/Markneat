import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit

@testable import MarkneatMobile

/// Moving blocks by their handle, through the press's own steps.
extension SnapshotTests {
    @Test func theCaretsBlockShowsAHandleThatDragsItAndATapSelectsIt() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("One\n\nTwo\n\nThree\n", caretAt: DocumentPosition(index: 2, offset: 0))
        let view = editor.view
        let handle = try #require(view.canvas.handle)
        #expect(handle.leaf == 2)
        let start = view.canvas.convert(CGPoint(x: handle.rect.midX, y: handle.rect.midY), to: nil)
        let geometry = view.engine.columnGeometry()
        let above = view.canvas.convert(CGPoint(x: handle.rect.midX, y: view.engine.blockTop(ofLeaf: 0, geometry) + 2), to: nil)

        view.beginHandleDrag(at: start)
        view.moveHandleDrag(to: above)
        #expect(view.engine.mounted.values.first { $0.leaf == 2 }?.view.textBlock.alpha ?? 1 < 1)
        #expect(view.canvas.dropIndicator != nil)
        view.endHandleDrag(dropping: true)
        #expect(editor.markdown == "Three\n\nOne\n\nTwo\n")
        #expect(view.engine.mounted.values.allSatisfy { $0.view.textBlock.alpha == 1 })
        #expect(view.canvas.dropIndicator == nil)
        #expect(view.engine.blockSelection == BlockSelection(anchor: 0, focus: 0))
        #expect(view.canvas.handle?.leaf == 0)

        view.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        let tapped = try #require(view.canvas.handle)
        #expect(tapped.leaf == 1)
        let tap = view.canvas.convert(CGPoint(x: tapped.rect.midX, y: tapped.rect.midY), to: nil)
        view.beginHandleDrag(at: tap)
        // A finger's drift.
        view.moveHandleDrag(to: CGPoint(x: tap.x + 4, y: tap.y + 5))
        view.endHandleDrag(dropping: true)
        #expect(view.engine.blockSelection == BlockSelection(anchor: 1, focus: 1))
        #expect(view.canvas.selectionDisplay?.isActivated == false)
        // As the text interaction's tap sets it.
        let caret = Place(DocumentPosition(index: 2, offset: 0))
        view.canvas.selectedTextRange = view.canvas.textRange(from: caret, to: caret)
        #expect(view.canvas.selectionDisplay?.isActivated == true)

        view.canvas.selectedTextRange = view.canvas.textRange(
            from: Place(DocumentPosition(index: 0, offset: 1)), to: Place(DocumentPosition(index: 1, offset: 1))
        )
        #expect(view.canvas.handle == nil)

        _ = view.canvas.resignFirstResponder()
        #expect(view.canvas.handle == nil)
    }

    @Test func aBlockOrTableSelectedWholeKeepsItsHandleAsItsTopScrollsAway() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show(String(repeating: "Words to fill a tall block. ", count: 120) + "\n\nTwo\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let view = editor.view
        view.engine.selectBlocks(BlockSelection(anchor: 0, focus: 0))

        view.engine.scroll(toTop: 300)
        view.layoutIfNeeded()

        #expect(view.canvas.handle?.leaf == 0)

        let rows = (1...60).map { "| \($0) |" }.joined(separator: "\n")
        editor.show("| A |\n|---|\n\(rows)\n", caretAt: DocumentPosition(index: 0, offset: 0))
        view.engine.selectBlocks(BlockSelection(anchor: 0, focus: 61))
        let geometry = view.engine.columnGeometry()
        view.engine.scroll(toTop: view.bounds.minY + view.engine.blockTop(ofLeaf: 61, geometry) + 2 - view.engine.visibleTop)
        view.layoutIfNeeded()
        #expect(view.canvas.handle?.leaf == 0)
    }
}
