import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

extension EditorWindowTests {
    /// Whether the swipe's move went to the item at `point`, or on to scrolling.
    @discardableResult
    private static func swipe(_ editing: Editing, at point: CGPoint, towardRight: Bool) -> Bool {
        let list = editing.list
        _ = list.tookItemSwipe(scroll(.began, travel: 0), at: { point })
        let took = list.tookItemSwipe(scroll(.changed, travel: towardRight ? 50 : -50), at: { point })
        _ = list.tookItemSwipe(scroll(.ended, travel: 0), at: { point })
        return took
    }

    @discardableResult
    private static func swipe(_ editing: Editing, leaf: Int, towardRight: Bool) -> Bool {
        let list = editing.list
        let point = CGPoint(x: list.canvas.bounds.midX, y: list.engine.blockTop(ofLeaf: leaf, list.engine.columnGeometry()) + 4)
        return swipe(editing, at: point, towardRight: towardRight)
    }

    private static func scroll(_ phase: NSEvent.Phase, travel: CGFloat) -> ItemSwipeTracker.Scroll {
        ItemSwipeTracker.Scroll(phase: phase, momentumPhase: [], delta: CGVector(dx: travel, dy: 0), isPrecise: true, isInverted: true)
    }

    /// A swipe moves the item under it, keeping the keyboard and caret where they were.
    @Test
    func aSwipeOnAnItemMovesItALevel() {
        let editing = Editing("- a\n- b\n\nPara\n")
        defer { editing.close() }
        editing.place(2, 2)
        let focused = editing.focused
        #expect(Self.swipe(editing, leaf: 1, towardRight: true))
        #expect(editing.markdown == "- a\n  - b\n\nPara\n")
        #expect(editing.focused === focused)
        #expect(editing.caret == DocumentPosition(index: 2, offset: 2))
        #expect(Self.swipe(editing, leaf: 1, towardRight: false))
        #expect(editing.markdown == "- a\n- b\n\nPara\n")

        editing.list.userInterfaceLayoutDirection = .rightToLeft
        #expect(Self.swipe(editing, leaf: 1, towardRight: false))
        #expect(editing.markdown == "- a\n  - b\n\nPara\n")
    }

    /// Off an item's text, a sideways swipe goes on to scroll, as a code block or table scrolls sideways.
    @Test
    func aSwipeOffAnItemsTextScrolls() throws {
        let editing = Editing("- a\n\n  ```\n  code\n  ```\n\n```\ncode\n```\n\nPara\n\n- [ ] task\n")
        defer { editing.close() }
        for leaf in 1...3 {
            #expect(!Self.swipe(editing, leaf: leaf, towardRight: true))
        }
        editing.list.layoutSubtreeIfNeeded()
        let box = try #require(editing.list.canvas.chrome.lazy.compactMap { item -> CGRect? in
            if case let .checkbox(rect, _, _, _) = item { rect } else { nil }
        }.first)
        #expect(!Self.swipe(editing, at: CGPoint(x: box.midX, y: box.midY), towardRight: true))
        #expect(editing.markdown == "- a\n\n  ```\n  code\n  ```\n\n```\ncode\n```\n\nPara\n\n- [ ] task\n")
    }

    /// AppKit scrolls off the main thread only while neither the list nor its canvas overrides `scrollWheel`.
    @Test
    func listKeepsResponsiveScrolling() {
        #expect(BlockListView.isCompatibleWithResponsiveScrolling)
        #expect(BlockListCanvas.isCompatibleWithResponsiveScrolling)
    }
}
