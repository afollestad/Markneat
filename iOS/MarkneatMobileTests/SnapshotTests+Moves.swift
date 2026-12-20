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

    @Test func aTallBlocksHandleSitsByItsFirstLineOrTheViewsTop() throws {
        let editor = try Editor()
        defer { editor.close() }
        let lines = (0..<120).map { "line \($0)" }
        let markdown = "```\n" + lines.joined(separator: "\n") + "\n```\n"
        editor.show(markdown, caretAt: DocumentPosition(index: 0, offset: 0))
        let view = editor.view
        let block = try #require(view.engine.mounted[view.engine.index.firstItem(ofLeaf: 0)]?.view)
        let line = block.canvasRect(fromView: view.engine.lineRect(at: 0, in: block))
        let rect = try #require(view.canvas.handle?.rect)
        #expect(rect.midY > line.minY && rect.midY < line.maxY)

        let offset = lines.prefix(100).reduce(0) { $0 + $1.utf16.count + 1 }
        view.engine.placeCaret(at: DocumentPosition(index: 0, offset: offset))
        view.layoutIfNeeded()
        #expect(view.engine.blockTop(ofLeaf: 0, view.engine.columnGeometry()) < view.engine.visibleTop)
        let pinned = try #require(view.canvas.handle)
        #expect(pinned.leaf == 0)
        #expect(abs(pinned.rect.minY - view.engine.visibleTop) <= 1)
    }

    @Test func aDragFromAHandlePinnedToTheTopScrollsOnlyOnceTheFingerHeadsUp() throws {
        let editor = try Editor()
        defer { editor.close() }
        let lines = (0..<120).map { "line \($0)" }
        editor.show("```\n" + lines.joined(separator: "\n") + "\n```\n\nAfter.\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let view = editor.view
        view.engine.placeCaret(at: DocumentPosition(index: 0, offset: lines.prefix(100).reduce(0) { $0 + $1.utf16.count + 1 }))
        view.layoutIfNeeded()
        let pinned = try #require(view.canvas.handle)
        let start = view.canvas.convert(CGPoint(x: pinned.rect.midX, y: pinned.rect.midY), to: nil)

        view.beginHandleDrag(at: start)
        defer { view.endHandleDrag(dropping: false) }
        view.moveHandleDrag(to: CGPoint(x: start.x, y: start.y + 20))
        #expect(view.engine.draggedUnit != nil)
        #expect(view.autoscrollSpeed(try #require(view.handleDrag)) == 0)
        view.moveHandleDrag(to: CGPoint(x: start.x, y: start.y - 4))
        #expect(view.autoscrollSpeed(try #require(view.handleDrag)) > 0)
        let top = view.convert(CGPoint(x: 0, y: view.bounds.inset(by: view.adjustedContentInset).minY), to: nil).y
        view.moveHandleDrag(to: CGPoint(x: start.x, y: top))
        #expect(abs(view.autoscrollSpeed(try #require(view.handleDrag)) - HandleDrag.edge) < 0.01)
    }

    @Test func aDragFromMidViewScrollsAsItNearsTheTop() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show((1...40).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let view = editor.view
        view.engine.scroll(toTop: 300)
        view.engine.placeCaret(at: DocumentPosition(index: 15, offset: 0))
        view.layoutIfNeeded()
        let handle = try #require(view.canvas.handle)
        let start = view.canvas.convert(CGPoint(x: handle.rect.midX, y: handle.rect.midY), to: nil)
        let top = view.convert(CGPoint(x: 0, y: view.bounds.inset(by: view.adjustedContentInset).minY), to: nil).y

        view.beginHandleDrag(at: start)
        defer { view.endHandleDrag(dropping: false) }
        view.moveHandleDrag(to: CGPoint(x: start.x, y: top + 30))
        #expect(abs(view.autoscrollSpeed(try #require(view.handleDrag)) - (HandleDrag.edge - 30)) < 0.01)
    }

    /// A swipe moves the item under it a level, leaving the keyboard down, and does nothing off an item or read-only.
    @Test func aSwipeOnAnItemMovesItALevel() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("- a\n- b\n\nPara\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let view = editor.view
        _ = view.canvas.resignFirstResponder()
        let geometry = view.engine.columnGeometry()
        func point(ofLeaf leaf: Int) -> CGPoint {
            CGPoint(x: view.canvas.bounds.midX, y: view.engine.blockTop(ofLeaf: leaf, geometry) + 4)
        }

        view.swiped(at: point(ofLeaf: 1), outward: false)
        #expect(editor.markdown == "- a\n  - b\n\nPara\n")
        #expect(!view.canvas.isFirstResponder)
        view.swiped(at: point(ofLeaf: 2), outward: false)
        #expect(editor.markdown == "- a\n  - b\n\nPara\n")
        view.swiped(at: point(ofLeaf: 1), outward: true)
        #expect(editor.markdown == "- a\n- b\n\nPara\n")
        view.swiped(at: point(ofLeaf: 1), outward: true)
        #expect(editor.markdown == "- a\n- b\n\nPara\n")

        view.engine.isEditable = false
        view.swiped(at: point(ofLeaf: 1), outward: false)
        #expect(editor.markdown == "- a\n- b\n\nPara\n")
    }
}
